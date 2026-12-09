import AppKit
import QuartzCore

struct IceShard {
    var point: CGPoint
    var length: CGFloat
    var width: CGFloat
}

final class IceFringe {
    private struct Rim {
        let ledge: Ledge
        var age: Double
    }
    private var rims: [CGWindowID: Rim] = [:]
    let layer = CAShapeLayer()
    private let light = CAShapeLayer()
    private let display: CGRect

    init(display: CGRect, scale: CGFloat) {
        self.display = display
        layer.frame = CGRect(origin:.zero,size:display.size)
        light.frame = layer.bounds
        layer.fillColor = CGColor(srgbRed:0.67,green:0.86,blue:0.93,alpha:0.85)
        layer.strokeColor = CGColor(srgbRed:0.35,green:0.56,blue:0.69,alpha:0.58)
        layer.lineWidth = 0.55
        light.fillColor = CGColor(gray:1,alpha:0.87)
        layer.contentsScale = scale
        light.contentsScale = scale
        layer.zPosition = 1
        layer.addSublayer(light)
    }

    func reset() {
        rims.removeAll()
        layer.path = nil
        light.path = nil
    }

    private func shards(_ rim: Rim) -> [IceShard] {
        guard rim.age > 3 else { return [] }
        let r = rim.ledge.frame
        var x = r.minX + 15 + CGFloat(rim.ledge.id % 19)
        var seed = UInt64(rim.ledge.id) + 1
        var result: [IceShard] = []
        while x < min(r.maxX - 7, display.maxX) {
            seed = seed &* 6364136223846793005 &+ 1
            let n = CGFloat((seed >> 33) % 100)/100
            let h = min(1, (rim.age-3)/(7+n*12)) * (6+n*n*28)
            if rim.ledge.bottomSpans.contains(where:{ $0.contains(x-4) && $0.contains(x+4) }) {
                result.append(IceShard(point:CGPoint(x:x,y:r.maxY),length:h,width:2+n*6))
            }
            x += 15 + CGFloat((seed >> 43) % 34)
        }
        return result
    }

    func update(_ ledges: [Ledge], dt: Double, enabled: Bool) -> [IceShard] {
        guard enabled else { if !rims.isEmpty { reset() }; return [] }
        var old = rims
        rims.removeAll(keepingCapacity:true)
        var falling: [IceShard] = []
        var dirty = false
        for ledge in ledges where ledge.kind == .window {
            let prev = old.removeValue(forKey:ledge.id)
            let still = prev?.ledge.frame == ledge.frame
            if !still, let prev { falling += shards(prev) }
            let age = min(24,(still ? prev?.age ?? 0 : 0) + dt)
            dirty = dirty || prev?.ledge != ledge || Int(age*3) != Int((prev?.age ?? 0)*3)
            rims[ledge.id] = Rim(ledge:ledge,age:age)
        }
        for rim in old.values { falling += shards(rim) }
        if dirty || !old.isEmpty {
            let body = CGMutablePath(), shine = CGMutablePath()
            for rim in rims.values {
                for shard in shards(rim) {
                    let x = shard.point.x-display.minX, y = display.maxY-shard.point.y
                    let w = shard.width/2, tip = CGPoint(x:x+w*0.25,y:y-shard.length)
                    body.move(to:CGPoint(x:x-w,y:y)); body.addLine(to:CGPoint(x:x+w,y:y))
                    body.addLine(to:tip); body.closeSubpath()
                    shine.move(to:CGPoint(x:x-w*0.6,y:y)); shine.addLine(to:CGPoint(x:x,y:y))
                    shine.addLine(to:tip); shine.closeSubpath()
                }
            }
            layer.path = body
            light.path = shine
        }
        return falling
    }
}
