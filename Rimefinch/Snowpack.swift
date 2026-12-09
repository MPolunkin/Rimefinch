import Foundation
import CoreGraphics

enum Intensity: String, CaseIterable {
    case light = "Light", normal = "Normal", blizzard = "Blizzard"
    var factor: Double {
        switch self { case .light: return 0.48; case .normal: return 1; case .blizzard: return 2.15 }
    }
}

// Sample the drift in narrow columns. A cut made by a blade or fingertip
// stays in the bank and slowly fills with fresh snow.
struct Bank {
    static let pitch: CGFloat = 8
    var ledge: Ledge
    var depth: CGFloat
    var offsets: [Int: CGFloat] = [:]

    func cell(at x: CGFloat) -> Int { Int(floor((x - ledge.frame.minX) / Self.pitch)) }
    func height(_ index: Int) -> CGFloat { max(0, depth + (offsets[index] ?? 0)) }
    func height(at x: CGFloat) -> CGFloat {
        let u = (x - ledge.frame.minX) / Self.pitch - 0.5
        let i = Int(floor(u))
        return height(i) + (height(i + 1) - height(i)) * (u - floor(u))
    }
    mutating func grow(_ amount: CGFloat) {
        let old = depth
        depth = min(ledge.kind.capacity, depth + amount)
        for (i, offset) in offsets {
            let h = max(0, old + offset)
            let next = h > ledge.kind.capacity ? max(ledge.kind.capacity, h - amount * 0.3)
                : min(ledge.kind.capacity, h + amount)
            offsets[i] = abs(next - depth) < 0.001 ? nil : next - depth
        }
    }
}

struct Release {
    let bank: Bank
    let push: CGFloat
}

struct PowderBurst {
    let point: CGPoint
    let mass: CGFloat
    let vx: CGFloat
    let lift: CGFloat
}

struct Snowpack {
    private(set) var banks: [CGWindowID: Bank] = [:]
    private(set) var editRevision = 0

    mutating func update(_ ledges: [Ledge], elapsed: Double, intensity: Intensity) -> [Release] {
        var old = banks
        banks.removeAll(keepingCapacity: true)
        var released: [Release] = []
        for ledge in ledges {
            var bank = old.removeValue(forKey: ledge.id) ?? Bank(ledge: ledge, depth: 0)
            let previous = bank.ledge.frame
            let dx = ledge.frame.minX - previous.minX
            let dy = ledge.frame.minY - previous.minY
            if max(abs(dx), abs(dy), abs(ledge.frame.width - previous.width)) >= 1 {
                if bank.depth >= 1.4 && !bank.ledge.spans.isEmpty {
                    released.append(Release(bank: bank, push: max(-105, min(105, dx * 5))))
                }
                bank.depth *= 0.24
                bank.offsets.removeAll()
            }
            bank.ledge = ledge
            if !ledge.spans.isEmpty { bank.grow(elapsed * 1.9 * intensity.factor) }
            banks[ledge.id] = bank
        }
        for bank in old.values where bank.depth >= 1.4 && !bank.ledge.spans.isEmpty {
            released.append(Release(bank: bank, push: 0))
        }
        return released
    }

    // Returns the volume removed (square points). Only columns inside exposed spans can move.
    mutating func clear(id: CGWindowID, from a: CGFloat, to b: CGFloat, fraction: CGFloat) -> CGFloat {
        guard var bank = banks[id] else { return 0 }
        var mass: CGFloat = 0
        for span in bank.ledge.spans {
            let lo = max(min(a,b), span.lowerBound), hi = min(max(a,b), span.upperBound)
            guard hi > lo else { continue }
            for i in bank.cell(at: lo)...bank.cell(at: hi) {
                let x = bank.ledge.frame.minX + (CGFloat(i) + 0.5) * Bank.pitch
                guard span.contains(x), x >= lo, x <= hi else { continue }
                let old = bank.height(i)
                let cut = old * fraction
                bank.offsets[i] = old - cut - bank.depth
                mass += cut * Bank.pitch
            }
        }
        if mass > 0 {
            banks[id] = bank
            editRevision &+= 1
        }
        return mass
    }

    mutating func push(from a: CGPoint, to b: CGPoint, seconds: Double) -> [PowderBurst] {
        let dx = b.x - a.x, dy = b.y - a.y
        let distance = hypot(dx, dy)
        guard distance >= 1 else { return [] }
        let speed = distance / max(0.008, seconds)
        let direction: CGFloat = dx >= 0 ? 1 : -1
        let radius: CGFloat = 12
        var bursts: [PowderBurst] = []
        for (id, snapshot) in banks {
            let y = snapshot.ledge.frame.minY
            // Clip the swept segment to the bank's vertical band first. A diagonal
            // flick must only shovel the part of its path that actually touches snow.
            var t0: CGFloat = 0, t1: CGFloat = 1
            let top = y - snapshot.ledge.kind.capacity - 32, bottom = y + 4
            if abs(dy) < 0.01 {
                guard a.y >= top && a.y <= bottom else { continue }
            } else {
                let p = (top-a.y)/dy, q = (bottom-a.y)/dy
                t0 = max(0, min(p,q)); t1 = min(1, max(p,q))
                guard t0 <= t1 else { continue }
            }
            let first = a.x + dx*t0, last = a.x + dx*t1
            for span in snapshot.ledge.spans {
                let lo = max(min(first,last)-radius, span.lowerBound)
                let hi = min(max(first,last)+radius, span.upperBound)
                guard hi > lo else { continue }
                var mass: CGFloat = 0
                for i in snapshot.cell(at: lo)...snapshot.cell(at: hi) {
                    let x = snapshot.ledge.frame.minX + (CGFloat(i)+0.5)*Bank.pitch
                    let t = abs(dx) < 0.1 ? t1 : min(t1,max(t0,(x-a.x)/dx))
                    let tipY = a.y + dy*t
                    guard x >= lo, x <= hi, span.contains(x), tipY >= y-snapshot.height(i)-5 && tipY <= bottom else { continue }
                    mass += clear(id: id, from: x-1, to: x+1, fraction: speed < 100 ? 0.45 : 0.90)
                }
                guard mass > 0, var bank = banks[id] else { continue }
                var loose = mass
                if speed >= 100 && speed < 760 && abs(dx) >= abs(dy)*0.6 {
                    let leading = direction > 0 ? hi : lo
                    for n in 1...4 {
                        let x = leading + direction * CGFloat(n) * Bank.pitch
                        guard span.contains(x) else { break }
                        let i = bank.cell(at:x), old = bank.height(i)
                        let add = min(max(0, 52-old), loose/Bank.pitch * 0.72)
                        bank.offsets[i] = old + add - bank.depth
                        loose -= add * Bank.pitch
                    }
                    banks[id] = bank
                }
                let point = CGPoint(x: min(hi,max(lo,last)), y: y - max(1,bank.depth*0.45))
                bursts.append(PowderBurst(point: point, mass: loose, vx: max(-480,min(480,dx/max(0.008,seconds)*0.52)),
                                          lift: speed < 100 ? 14 : min(260,speed*0.22)))
            }
        }
        return bursts
    }
}
