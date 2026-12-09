import AppKit
import QuartzCore

final class SnowPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isFloatingPanel = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        level = .init(rawValue: Surfaces.dockLevel + 1)
        setFrame(screen.frame, display: false)
    }
}

private struct Flight {
    let layer: CALayer
    let start: CGPoint
    let speed: CGFloat
    let wind: CGFloat
    let sway: CGFloat
    let settles: Bool
    let phase: CGFloat
    let birth: TimeInterval
    var last: CGPoint

    func point(at age: TimeInterval) -> CGPoint {
        CGPoint(x: start.x + wind * age + sway * (sin(age * 0.87 + phase) - sin(phase)),
                y: start.y + speed * age)
    }
}

final class SnowScene {
    let panel: SnowPanel
    let display: CGRect
    private let root = CALayer()
    private let cap = CAShapeLayer()
    private let scale: CGFloat
    private var pack = Snowpack()
    private var drawn: [CGWindowID: Bank] = [:]
    private var flights: [Flight] = []
    private var debris: [(layer: CALayer, expires: Double)] = []
    private var needsSeed = true
    private let ice: IceFringe
    private(set) var actors: WinterActors!
    private var drawnRevision = 0
    var requestPlow = false

    init(screen: NSScreen, bounds: CGRect) {
        panel = SnowPanel(screen: screen)
        display = bounds
        scale = screen.backingScaleFactor
        ice = IceFringe(display:bounds,scale:scale)
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        root.frame = view.bounds
        root.contentsScale = scale
        root.masksToBounds = true
        view.layer = root
        view.wantsLayer = true
        panel.contentView = view
        cap.frame = root.bounds
        cap.contentsScale = scale
        cap.fillColor = CGColor(srgbRed: 0.96, green: 0.985, blue: 1, alpha: 0.98)
        cap.strokeColor = CGColor(srgbRed: 0.36, green: 0.54, blue: 0.64, alpha: 0.66)
        cap.lineWidth = 0.85
        cap.zPosition = 1
        root.addSublayer(cap)
        root.addSublayer(ice.layer)
        actors = WinterActors(root:root,overlay:panel,display:display)
        actors.powder = { [weak self] burst in self?.spray(burst, now:CACurrentMediaTime()) }
    }

    func clear() {
        actors.reset()
        ice.reset()
        requestPlow = false
        panel.orderOut(nil)
        for flake in flights { flake.layer.removeFromSuperlayer() }
        for piece in debris { piece.layer.removeFromSuperlayer() }
        flights.removeAll()
        debris.removeAll()
        pack = Snowpack()
        drawn.removeAll()
        cap.path = nil
        needsSeed = true
    }

    // Scene layers use AppKit's y-up coordinates. Geometry, collisions and paths
    // otherwise stay in global Quartz points, including on displays above the main one.
    private func local(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - display.minX, y: display.maxY - p.y)
    }

    func step(windows: [WindowRecord]?, intensity: Intensity, now: Double, elapsed: Double, options: WinterOptions = WinterOptions()) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let ledges = Surfaces.ledges(in: windows ?? [], on: display, landscape:true)
        for shard in ice.update(ledges,dt:elapsed,enabled:options.icicles) where windows != nil {
            dropIce(shard,now:now)
        }
        let releases = pack.update(ledges.filter { options.surfaces.contains($0.kind) }, elapsed: elapsed, intensity: intensity)
        if windows != nil {
            for release in releases where options.surfaces.contains(release.bank.ledge.kind) { scatter(release, now: now) }
        }
        actors.update(pack:&pack,options:options,now:now,dt:elapsed,requestPlow:requestPlow)
        requestPlow = false
        if drawnRevision != pack.editRevision || drawn.count != pack.banks.count || pack.banks.contains(where: { id, bank in
            guard let previous = drawn[id] else { return true }
            return previous.ledge != bank.ledge || abs(previous.depth - bank.depth) >= 0.25
                || (bank.depth == bank.ledge.kind.capacity && previous.depth != bank.depth)
                || bank.offsets != previous.offsets
        }) {
            drawBanks()
            drawn = pack.banks
            drawnRevision = pack.editRevision
        }
        debris.removeAll { piece in
            if piece.expires > now { return false }
            piece.layer.removeFromSuperlayer()
            return true
        }

        let target = max(16, min(560, Int(display.width * display.height / 9500 * intensity.factor)))
        for i in flights.indices.reversed() {
            let f = flights[i]
            let p = f.point(at: now - f.birth)
            let landed = f.settles && pack.banks.values.contains { bank in
                let y = bank.ledge.frame.minY - bank.height(at:p.x) * 0.7
                guard f.last.y <= y, y <= p.y, p.y > f.last.y else { return false }
                let x = f.last.x + (p.x - f.last.x) * (y - f.last.y) / (p.y - f.last.y)
                return bank.ledge.spans.contains { $0.contains(x) }
            }
            if landed || p.y > display.maxY + 8 || flights.count > target {
                f.layer.removeFromSuperlayer()
                flights.remove(at: i)
            } else {
                flights[i].last = p
            }
        }
        while flights.count < target {
            let y = needsSeed ? CGFloat.random(in: display.minY...display.maxY) : display.minY - 5
            spawn(y: y, intensity: intensity, now: now)
        }
        needsSeed = false
    }

    private func spawn(y: CGFloat, intensity: Intensity, now: Double) {
        let layer = CALayer()
        let size = CGFloat.random(in: 2.2...5.8)
        layer.bounds.size = CGSize(width: size, height: size)
        layer.cornerRadius = size / 2
        layer.backgroundColor = CGColor(gray: 1, alpha: 1)
        layer.borderColor = CGColor(srgbRed: 0.53, green: 0.68, blue: 0.75, alpha: 0.7)
        layer.borderWidth = 0.65
        layer.opacity = Float.random(in: 0.60...1)
        let start = CGPoint(x: CGFloat.random(in: (display.minX - 38)...display.maxX), y: y)
        let flight = Flight(layer: layer, start: start, speed: (32 + size * 9) * (0.85 + intensity.factor * 0.15),
                            wind: .random(in: 0...11), sway: .random(in: 6...20),
                            settles: Double.random(in: 0..<1) < 0.64, phase: .random(in: 0...(.pi * 2)), birth: now, last: start)
        let duration = (display.maxY + 12 - start.y) / flight.speed
        let steps = max(2, Int(ceil(duration * 2)))
        let path = CAKeyframeAnimation(keyPath: "position")
        path.values = (0...steps).map { local(flight.point(at: duration * Double($0) / Double(steps))) }
        path.duration = duration
        path.calculationMode = .linear
        layer.position = local(flight.point(at: duration))
        root.addSublayer(layer)
        layer.add(path, forKey: "fall")
        flights.append(flight)
    }

    private func drawBanks() {
        let path = CGMutablePath()
        for (id, bank) in pack.banks where bank.depth > 0.15 {
            let y = bank.ledge.frame.minY + 0.5
            for span in bank.ledge.spans {
                let width = span.upperBound - span.lowerBound
                let samples = max(3, Int(ceil(width / 5)))
                path.move(to: local(CGPoint(x: span.lowerBound, y: y)))
                for i in 0...samples {
                    let x = span.lowerBound + width * CGFloat(i) / CGFloat(samples)
                    let u = x - bank.ledge.frame.minX + CGFloat(id % 257)
                    let profile = 0.76 + 0.15 * sin(u / 36) + 0.085 * cos(u / 13)
                    let taper = min(1, (min(x - span.lowerBound, span.upperBound - x) + 0.15) / 8)
                    let h = bank.height(at:x) * profile * sqrt(max(0, taper))
                    path.addLine(to: local(CGPoint(x: x, y: y - h)))
                }
                path.addLine(to: local(CGPoint(x: span.upperBound, y: y)))
                path.closeSubpath()
            }
        }
        cap.path = path
    }

    func push(from a: CGPoint, to b: CGPoint, seconds: Double, now: Double) {
        let bursts = pack.push(from:a,to:b,seconds:seconds)
        guard !bursts.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for burst in bursts { spray(burst,now:now) }
        drawBanks()
        drawn = pack.banks
        drawnRevision = pack.editRevision
        CATransaction.commit()
    }

    private func spray(_ burst: PowderBurst, now: Double) {
        guard burst.mass > 1 else { return }
        let count = max(1, min(38, Int(sqrt(burst.mass)*0.85)))
        for _ in 0..<count where debris.count < 280 {
            let dot = CALayer()
            let r = CGFloat.random(in:1...max(2,min(5,sqrt(burst.mass)*0.12)))
            dot.bounds.size = CGSize(width:r*2,height:r*1.6)
            dot.cornerRadius = r*0.8
            dot.backgroundColor = cap.fillColor; dot.borderWidth = 0.45; dot.borderColor = cap.strokeColor
            let start = CGPoint(x:burst.point.x + .random(in:-4...4),y:burst.point.y)
            toss(dot,point:start,vx:burst.vx * .random(in:0.35...1.05) + .random(in:-35...35),
                 vy: -burst.lift * .random(in:0.4...1.15),duration:.random(in:0.48...1.08),now:now)
        }
    }

    private func dropIce(_ shard: IceShard, now: Double) {
        guard shard.length > 2 && debris.count < 280 else { return }
        let layer = CAShapeLayer(), path = CGMutablePath()
        path.move(to:CGPoint(x:-shard.width/2,y:shard.length/2))
        path.addLine(to:CGPoint(x:shard.width/2,y:shard.length/2))
        path.addLine(to:CGPoint(x:0,y:-shard.length/2)); path.closeSubpath()
        layer.path = path; layer.fillColor = ice.layer.fillColor; layer.strokeColor = ice.layer.strokeColor; layer.lineWidth = 0.6
        toss(layer,point:CGPoint(x:shard.point.x,y:shard.point.y+shard.length/2),vx:.random(in:-42...42),
             vy:4,duration:0.95,now:now)
    }

    private func toss(_ layer: CALayer, point: CGPoint, vx: CGFloat, vy: CGFloat, duration: Double, now: Double) {
        let fall = CAKeyframeAnimation(keyPath:"position")
        fall.values = (0...12).map { i -> CGPoint in
            let t = duration*Double(i)/12
            return local(CGPoint(x:point.x+vx*t,y:point.y+vy*t+240*t*t))
        }
        let spin = CABasicAnimation(keyPath:"transform.rotation.z")
        spin.fromValue = 0; spin.toValue = Double.random(in:-2.8...2.8)
        let fade = CAKeyframeAnimation(keyPath:"opacity")
        fade.values = [1,1,0]; fade.keyTimes = [0,0.62,1]
        for anim: CAAnimation in [fall,spin,fade] { anim.duration = duration }
        let g = CAAnimationGroup(); g.animations = [fall,spin,fade]; g.duration = duration
        layer.zPosition = 6; layer.opacity = 0
        root.addSublayer(layer); layer.add(g,forKey:"scatter")
        debris.append((layer,now+duration))
    }

    private func scatter(_ release: Release, now: Double) {
        let bank = release.bank
        for span in bank.ledge.spans {
            let width = span.upperBound - span.lowerBound
            let count = min(32, max(1, Int(width / 23)))
            for i in 0..<count where debris.count < 250 {
                let x = span.lowerBound + width * (CGFloat(i) + .random(in: 0.15...0.85)) / CGFloat(count)
                let depth = bank.height(at:x)
                guard depth >= 1 else { continue }
                let y = bank.ledge.frame.minY - depth * 0.45
                let chunk = CALayer()
                let h = max(2.5, depth * .random(in: 0.42...0.85))
                chunk.bounds.size = CGSize(width: min(width, h * .random(in: 1.2...2.8)), height: h)
                chunk.cornerRadius = h * 0.44
                chunk.backgroundColor = CGColor(gray: 0.99, alpha: 0.99)
                chunk.borderColor = cap.strokeColor
                chunk.borderWidth = 0.8
                chunk.zPosition = 2
                let vx = release.push + CGFloat.random(in: -40...40)
                let vy = CGFloat.random(in: -35...12)
                let duration = Double.random(in: 0.8...1.5)
                let fall = CAKeyframeAnimation(keyPath: "position")
                fall.values = (0...12).map { i -> CGPoint in
                    let t = duration * Double(i) / 12
                    return local(CGPoint(x: x + vx * t, y: y + vy * t + 165 * t * t))
                }
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = Double.random(in: -2.6...2.6)
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [1, 1, 0]
                fade.keyTimes = [0, 0.62, 1]
                let group = CAAnimationGroup()
                fall.duration = duration
                spin.duration = duration
                fade.duration = duration
                group.animations = [fall, spin, fade]
                group.duration = duration
                chunk.opacity = 0
                root.addSublayer(chunk)
                chunk.add(group, forKey: "shed")
                debris.append((chunk, now + duration))
            }
        }
    }
}
