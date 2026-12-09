import AppKit
import QuartzCore

private enum Ball: String, CaseIterable {
    case base = "FinchBase", chest = "FinchChest", head = "FinchHead"
    var size: CGSize {
        switch self {
        case .base: return CGSize(width:43,height:35)
        case .chest: return CGSize(width:36,height:32)
        case .head: return CGSize(width:36,height:33)
        }
    }
}

private enum Illustration {
    static let images: [String:CGImage] = Dictionary(uniqueKeysWithValues:
        (Ball.allCases.map(\.rawValue) + ["Twig","Snowcat"]).compactMap { name in
            guard let image = NSImage(named:name)?.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return nil }
            return (name,image)
        })
    static func sprite(_ name: String, size: CGSize) -> CALayer {
        let layer = CALayer()
        layer.bounds.size = size
        layer.contents = images[name]
        layer.contentsGravity = .resizeAspect
        return layer
    }
}

private struct Berth: Equatable {
    let id: CGWindowID
    let span: ClosedRange<CGFloat>
    let y: CGFloat
}

private final class HitPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class SnowmanHitView: NSView {
    var balls: [CGRect] = []
    var knock: ((Int) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.025).setFill()
        for r in balls { NSBezierPath(ovalIn:r).fill() }
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow,from:nil)
        if let i = balls.lastIndex(where: { NSBezierPath(ovalIn:$0).contains(p) }) { knock?(i) }
    }
}

private final class Snowman {
    let model = CALayer()
    let x: CGFloat
    let facing: CGFloat
    var balls = Ball.allCases
    var sprites: [CALayer] = []
    var hitPanel: HitPanel?
    var age = 0.0
    let meltAt = Double.random(in: 40...65)

    init(x: CGFloat, facing: CGFloat) {
        self.x = x
        self.facing = facing
    }

    var frames: [CGRect] {
        var base: CGFloat = 0
        return balls.map { part in
            let size = part.size
            defer { base += size.height * 0.69 }
            return CGRect(x: -size.width/2, y: base, width: size.width, height: size.height)
        }
    }

    var chestHeight: CGFloat? {
        guard let index = balls.firstIndex(of: .chest) else { return nil }
        return frames[index].midY
    }
}

private enum SnowballTarget {
    case ledge(Ledge)
    case opponent(Snowman)
}

private struct Throw {
    let target: SnowballTarget
    let point: CGPoint
    let arrival: Double
    let layer: CALayer
}

// The snowmen share a throwing turn, but have independent bodies and click targets.
final class WinterActors {
    private let root: CALayer
    private let overlay: SnowPanel
    private let display: CGRect
    private let stage = CALayer()
    private var berth: Berth?
    private var cat: CALayer?
    private var load: CAShapeLayer?
    private var plowAge = 0.0, plowDuration = 0.0
    private var previousBlade: CGFloat = 0, cargo: CGFloat = 0
    private var snowSite: Berth?
    private var snowmen: [Snowman] = []
    private var nextThrower = 0
    private var throwIn = 0.0
    private var nextPlow = 35.0
    private var automaticTrip = false
    private var fleeting: [(CALayer,Double)] = []
    private var pendingBalls: [Throw] = []
    private var lastTime = 0.0
    private(set) var plowActive = false
    var snowmanCount: Int { snowmen.count }
    var canBuild: Bool { snowSite != nil && snowmen.count < 2 }
    private(set) var onDock = false
    var hasRoute: Bool { berth != nil }
    var powder: ((PowderBurst) -> Void)?

    init(root: CALayer, overlay: SnowPanel, display: CGRect) {
        self.root = root; self.overlay = overlay; self.display = display
        stage.frame = root.bounds
        stage.zPosition = 5
        root.addSublayer(stage)
    }

    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x:p.x-display.minX,y:display.maxY-p.y) }

    func reset() {
        clearSnowmen()
        snowSite = nil
        endPlow()
        for (layer,_) in fleeting { layer.removeFromSuperlayer() }
        fleeting.removeAll()
        berth = nil
        nextPlow = 35
    }

    private func track(_ layer: CALayer, until end: Double) {
        stage.addSublayer(layer)
        fleeting.append((layer,end))
    }

    // Move on a parabola in local (y-up) points. Rolling and release share the same trajectory.
    private func arc(_ layer: CALayer, from a: CGPoint, to b: CGPoint, rise: CGFloat,
                     duration: Double, rotations: Double = 0, delay: Double = 0) {
        let motion = CAKeyframeAnimation(keyPath:"position")
        motion.values = (0...20).map { i -> CGPoint in
            let t = Double(i)/20
            return CGPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t+4*rise*t*(1-t))
        }
        motion.duration = duration
        let spin = CABasicAnimation(keyPath:"transform.rotation.z")
        spin.fromValue = rotations; spin.toValue = 0; spin.duration = duration
        let group = CAAnimationGroup()
        group.animations = [motion,spin]; group.duration = duration
        group.beginTime = layer.convertTime(CACurrentMediaTime(),from:nil)+delay
        group.fillMode = .backwards
        layer.position = b
        layer.add(group,forKey:"travel")
    }

    private func workableBerth(_ banks: [CGWindowID:Bank], forPair: Bool = false) -> Berth? {
        for kind in [SurfaceKind.dock,.ground] {
            let minimumWidth: CGFloat = forPair ? 140 : (kind == .dock ? 32 : 65)
            let candidates = banks.values.filter { $0.ledge.kind == kind }
            for bank in candidates {
                if let span = bank.ledge.spans.filter({ $0.upperBound-$0.lowerBound >= minimumWidth })
                    .max(by:{ $0.upperBound-$0.lowerBound < $1.upperBound-$1.lowerBound }) {
                    return Berth(id:bank.ledge.id,span:span,y:bank.ledge.frame.minY)
                }
            }
        }
        return nil
    }

    func update(pack: inout Snowpack, options: WinterOptions, now: Double, dt: Double,
                requestPlow: Bool) {
        lastTime = now
        let site = workableBerth(pack.banks)
        onDock = site.flatMap { pack.banks[$0.id]?.ledge.kind } == .dock
        if site != berth {
            endPlow()
            berth = site
        }
        // A narrow side Dock can carry the plow but cannot fit two snowmen.
        let ledge = workableBerth(pack.banks, forPair: true)
        if ledge != snowSite || !options.snowman {
            clearSnowmen()
            snowSite = ledge
        }
        fleeting.removeAll { layer, deadline in
            if deadline > now { return false }
            layer.removeFromSuperlayer()
            return true
        }
        if !options.automaticPlow {
            if automaticTrip { endPlow() }
            nextPlow = 35
        } else {
            nextPlow -= dt
        }
        if let site {
            if !plowActive && (requestPlow || nextPlow <= 0) {
                automaticTrip = !requestPlow
                startPlow(site)
                nextPlow = .random(in: 70...105)
            }
            if plowActive { advancePlow(site, dt: dt, pack: &pack) }
        }
        updateThrows(pack: pack, enabled: options.snowballs && options.snowman, now: now)
        guard let ledge, !snowmen.isEmpty else { return }
        for man in snowmen {
            man.age += dt
            if man.age > man.meltAt {
                melt(man, on: ledge)
            } else if man.age > 2.2 && man.hitPanel == nil {
                installHitPanel(for: man, on: ledge)
            }
        }
        guard options.snowballs, !snowmen.isEmpty else { return }
        throwIn -= dt
        guard throwIn <= 0, snowmen.allSatisfy({ $0.age >= 2.2 && $0.chestHeight != nil }) else { return }
        let sender = snowmen[nextThrower]
        if snowmen.count == 2 {
            nextThrower = 1 - nextThrower
            let opponent = snowmen[nextThrower]
            let point = CGPoint(x: opponent.x, y: ledge.y - (opponent.chestHeight ?? 40))
            launch(from: sender, on: ledge, to: point, target: .opponent(opponent), now: now)
            throwIn = .random(in: 1.65...2.35)
        } else {
            throwAtSurface(from: sender, on: ledge, pack: pack, now: now)
            throwIn = .random(in: 7...15)
        }
    }

    private func startPlow(_ site: Berth) {
        let vehicle = CALayer()
        vehicle.bounds.size = CGSize(width:62,height:34)
        let art = Illustration.sprite("Snowcat",size:vehicle.bounds.size)
        art.position = CGPoint(x:31,y:17); vehicle.addSublayer(art)
        let lamp = CALayer()
        lamp.frame = CGRect(x:28,y:29,width:6,height:5); lamp.cornerRadius = 2
        lamp.backgroundColor = CGColor(srgbRed:1,green:0.69,blue:0.12,alpha:1)
        lamp.shadowColor = lamp.backgroundColor; lamp.shadowOpacity = 1; lamp.shadowRadius = 4; lamp.shadowOffset = .zero
        let blink = CABasicAnimation(keyPath:"opacity")
        blink.fromValue = 0.23; blink.toValue = 1; blink.duration = 0.3; blink.autoreverses = true; blink.repeatCount = .infinity
        lamp.add(blink,forKey:"beacon"); vehicle.addSublayer(lamp)
        let mound = CAShapeLayer()
        mound.fillColor = CGColor(srgbRed:0.94,green:0.98,blue:1,alpha:1)
        mound.strokeColor = CGColor(srgbRed:0.57,green:0.71,blue:0.76,alpha:1); mound.lineWidth = 0.7
        vehicle.addSublayer(mound)
        let begin = site.span.lowerBound, end = site.span.upperBound
        plowDuration = max(1.6,(end-begin)/145)
        let y = site.y-17
        stage.addSublayer(vehicle)
        arc(vehicle,from:local(CGPoint(x:begin-25,y:y)),to:local(CGPoint(x:end-25,y:y)),rise:0,duration:plowDuration)
        cat = vehicle; load = mound; plowAge = 0; cargo = 0; previousBlade = begin
        plowActive = true
    }

    private func advancePlow(_ site: Berth, dt: Double, pack: inout Snowpack) {
        plowAge += dt
        let t = min(1,plowAge/plowDuration)
        let blade = site.span.lowerBound + (site.span.upperBound-site.span.lowerBound)*t
        cargo += pack.clear(id:site.id,from:previousBlade,to:blade,fraction:1)
        let lastBlade = previousBlade
        previousBlade = blade
        let h = min(32,sqrt(cargo)*0.43), w = min(48,h*1.5)
        let p = CGMutablePath()
        p.move(to:CGPoint(x:55,y:2)); p.addQuadCurve(to:CGPoint(x:56+w*0.43,y:h),control:CGPoint(x:55,y:h*0.9))
        p.addQuadCurve(to:CGPoint(x:55+w,y:2),control:CGPoint(x:56+w*0.81,y:h+2)); p.closeSubpath()
        load?.path = p
        if site == snowSite {
            for man in snowmen where (lastBlade - 26 ... blade + 26).contains(man.x) {
                melt(man, on: site, collision: true)
            }
        }
        if t >= 1 {
            if cargo > 1 { powder?(PowderBurst(point:CGPoint(x:blade-3,y:site.y-5),mass:cargo,vx:160,lift:130)) }
            endPlow()
        }
    }

    private func endPlow() {
        automaticTrip = false
        cat?.removeFromSuperlayer(); cat = nil; load = nil; plowActive = false
    }

    func buildSnowman() {
        guard let site = snowSite, canBuild else { return }
        let width = site.span.upperBound - site.span.lowerBound
        let center = site.span.lowerBound + width / 2
        let offset = min(260, max(45, width * 0.23))
        let placeLeft = snowmen.first?.facing == -1
        let man = Snowman(x: center + (placeLeft ? -offset : offset), facing: placeLeft ? 1 : -1)
        snowmen.append(man)
        nextThrower = 0
        throwIn = snowmen.count == 2 ? 2.6 : 5
        man.model.position = local(CGPoint(x: man.x, y: site.y))
        stage.addSublayer(man.model)
        for (index, rect) in man.frames.enumerated() {
            let part = man.balls[index]
            let sprite = Illustration.sprite(part.rawValue, size: rect.size)
            // The original carrot points left. Mirror the left character's face
            // and the right character's throwing arm to point into the gap.
            if part == .head && man.facing > 0 {
                sprite.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
            }
            man.model.addSublayer(sprite)
            man.sprites.append(sprite)
            let start = CGPoint(x: man.facing * min(128, offset), y: rect.height / 2)
            arc(sprite, from: start, to: CGPoint(x: rect.midX, y: rect.midY),
                rise: index == 0 ? 1 : 23, duration: 1.1,
                rotations: -man.facing * 4.8, delay: Double(index) * 0.55)
        }
        let chest = man.sprites[1]
        let arm = Illustration.sprite("Twig", size: CGSize(width: 24, height: 20))
        arm.anchorPoint = CGPoint(x: 0.10, y: 0.13)
        arm.position = CGPoint(x: 18 + man.facing * 14, y: 16)
        let shoulder = CALayer()
        shoulder.frame = chest.bounds
        chest.addSublayer(shoulder)
        shoulder.addSublayer(arm)
        if man.facing < 0 { arm.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1)) }
        let wave = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        wave.values = [0, 0.44, -0.14, 0.36, 0, 0].map { $0 * man.facing }
        wave.keyTimes = [0, 0.10, 0.17, 0.25, 0.32, 1]
        wave.duration = 4.5
        wave.repeatCount = .infinity
        shoulder.add(wave, forKey: "wave")
    }

    private func installHitPanel(for man: Snowman, on site: Berth) {
        let rects = man.frames
        let height = rects.map(\.maxY).max() ?? 0
        guard height > 0 else { return }
        let p = local(CGPoint(x:man.x,y:site.y))
        let f = CGRect(x:overlay.frame.minX+p.x-22,y:overlay.frame.minY+p.y,width:44,height:height)
        let panel = HitPanel(contentRect:f,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.level = .init(rawValue:overlay.level.rawValue+1)
        panel.collectionBehavior = overlay.collectionBehavior; panel.isOpaque = false
        panel.hasShadow = false; panel.backgroundColor = .clear; panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let v = SnowmanHitView(frame:CGRect(origin:.zero,size:f.size))
        v.balls = rects.map { $0.offsetBy(dx:22,dy:0).insetBy(dx:2,dy:2) }
        v.knock = { [weak self, weak man] index in
            if let man { self?.knock(index, from: man) }
        }
        panel.contentView = v
        panel.setFrame(f, display: false)
        panel.orderFrontRegardless()
        man.hitPanel = panel
    }

    private func knock(_ index: Int, from man: Snowman) {
        guard let site = snowSite, man.balls.indices.contains(index) else { return }
        let frame = man.frames[index]
        powder?(PowderBurst(point: CGPoint(x: man.x, y: site.y - frame.midY), mass: 650, vx: 24, lift: 140))
        if man.balls[index] == .chest, let head = man.balls.firstIndex(of: .head) {
            drop(head, from: man, on: site, vx: 48)
        }
        man.sprites.remove(at: index).removeFromSuperlayer()
        man.balls.remove(at: index)
        man.hitPanel?.close()
        man.hitPanel = nil
        if man.balls.isEmpty { remove(man); return }
        for (i, rect) in man.frames.enumerated() {
            let sprite = man.sprites[i]
            arc(sprite, from: sprite.position, to: CGPoint(x: rect.midX, y: rect.midY), rise: 3, duration: 0.24)
        }
        installHitPanel(for: man, on: site)
    }

    private func drop(_ index: Int, from man: Snowman, on site: Berth, vx: CGFloat) {
        let frame = man.frames[index]
        let start = local(CGPoint(x: man.x, y: site.y - frame.midY))
        let ball = man.sprites.remove(at: index)
        man.balls.remove(at: index)
        track(ball, until: lastTime + 0.85)
        arc(ball, from: start, to: CGPoint(x: start.x + vx, y: start.y - 125), rise: 38, duration: 0.85, rotations: -2.8)
    }

    private func melt(_ man: Snowman, on site: Berth, collision: Bool = false) {
        if let head = man.balls.firstIndex(of: .head) {
            drop(head, from: man, on: site, vx: collision ? 92 : 38)
        }
        remove(man)
        if !collision {
            let nose = CAShapeLayer(), path = CGMutablePath()
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: 12, y: 3))
            path.addLine(to: CGPoint(x: 10, y: 0))
            path.closeSubpath()
            nose.path = path
            nose.fillColor = CGColor(srgbRed: 0.88, green: 0.49, blue: 0.21, alpha: 1)
            let start = local(CGPoint(x: man.x + man.facing * 10, y: site.y - 62))
            track(nose, until: lastTime + 0.8)
            arc(nose, from: start, to: CGPoint(x: start.x + man.facing * 22, y: start.y - 95),
                rise: 5, duration: 0.8, rotations: 3)
            track(man.model, until: lastTime + 1.2)
            let shrink = CABasicAnimation(keyPath: "transform.scale.y")
            shrink.fromValue = 1
            shrink.toValue = 0.03
            shrink.duration = 1.2
            man.model.transform = CATransform3DMakeScale(1, 0.03, 1)
            man.model.add(shrink, forKey: "melt")
        }
        powder?(PowderBurst(point: CGPoint(x: man.x, y: site.y - 12), mass: collision ? 1400 : 120,
                            vx: collision ? 120 : 8, lift: collision ? 135 : 18))
    }

    private func remove(_ man: Snowman) {
        man.hitPanel?.close()
        man.hitPanel = nil
        man.model.removeFromSuperlayer()
        snowmen.removeAll { $0 === man }
        nextThrower = 0
        throwIn = 5
    }

    private func clearSnowmen() {
        for man in snowmen { remove(man) }
        for shot in pendingBalls { shot.layer.removeFromSuperlayer() }
        pendingBalls.removeAll()
    }

    private func throwAtSurface(from man: Snowman, on site: Berth, pack: Snowpack, now: Double) {
        let targets = pack.banks.values.filter { !$0.ledge.spans.isEmpty && [.window,.icon,.dock,.widget].contains($0.ledge.kind) }
        guard let bank = targets.randomElement() ?? pack.banks[site.id],
              let span = bank.ledge.spans.randomElement() else { return }
        let point = CGPoint(x: CGFloat.random(in: span), y: bank.ledge.frame.minY + 2)
        launch(from: man, on: site, to: point, target: .ledge(bank.ledge), now: now)
    }

    private func launch(from man: Snowman, on site: Berth, to point: CGPoint, target: SnowballTarget, now: Double) {
        guard let height = man.chestHeight else { return }
        let ball = CALayer()
        ball.bounds.size = CGSize(width: 10, height: 10)
        ball.cornerRadius = 5
        ball.backgroundColor = CGColor(gray: 1, alpha: 1)
        ball.borderWidth = 0.7
        ball.borderColor = CGColor(gray: 0.65, alpha: 1)
        let start = local(CGPoint(x: man.x + man.facing * 25, y: site.y - height - 8))
        let toss = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        toss.values = [0, -0.12 * man.facing, 0.15 * man.facing, 0]
        toss.duration = 0.36
        man.model.add(toss, forKey: "throw")
        stage.addSublayer(ball)
        arc(ball, from: start, to: local(point), rise: 65, duration: 0.75)
        pendingBalls.append(Throw(target: target, point: point, arrival: now + 0.75, layer: ball))
    }

    private func updateThrows(pack: Snowpack, enabled: Bool, now: Double) {
        for shot in pendingBalls where !enabled || shot.arrival <= now {
            shot.layer.removeFromSuperlayer()
            guard enabled else { continue }
            switch shot.target {
            case .ledge(let ledge):
                guard let bank = pack.banks[ledge.id], bank.ledge.frame == ledge.frame,
                      bank.ledge.spans.contains(where: { $0.contains(shot.point.x) }) else { continue }
                splat(shot.point, now: now)
            case .opponent(let target):
                guard snowmen.contains(where: { $0 === target }), target.chestHeight != nil else { continue }
                let recoil = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                recoil.values = [0, target.facing * 0.19, -target.facing * 0.06, 0]
                recoil.duration = 0.42
                target.model.add(recoil, forKey: "hit")
                powder?(PowderBurst(point: shot.point, mass: 190, vx: -target.facing * 45, lift: 80))
            }
        }
        pendingBalls.removeAll { !enabled || $0.arrival <= now }
    }

    private func splat(_ point: CGPoint, now: Double) {
        let s = CAShapeLayer(), path = CGMutablePath()
        path.addEllipse(in:CGRect(x:-8,y:-4,width:16,height:8))
        path.addEllipse(in:CGRect(x:-10,y:0,width:5,height:4))
        path.addEllipse(in:CGRect(x:5,y:3,width:4,height:3))
        s.path = path; s.fillColor = CGColor(gray:0.99,alpha:0.92)
        let a = local(point); track(s,until:now+1.8)
        arc(s,from:a,to:CGPoint(x:a.x,y:a.y-24),rise:0,duration:1.8)
        let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = 1; fade.toValue = 0; fade.duration = 1.8
        s.opacity = 0; s.add(fade,forKey:"melt")
    }
}
