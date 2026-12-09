import AppKit
import QuartzCore

// Listen to mouse drags without taking ownership of another application's event.
// The periodic sample also covers systems that limit global event delivery.
final class SnowPointer {
    var stroke: ((CGPoint,CGPoint,Double,Double) -> Void)?
    private var monitor: Any?
    private var previous: (CGPoint,Double)?
    private var lastEvent = -Double.infinity

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.leftMouseDragged,.leftMouseUp]) { [weak self] e in
            guard let self else { return }
            let now = CACurrentMediaTime()
            self.lastEvent = now
            if e.type == .leftMouseUp { self.previous = nil; return }
            let point = e.cgEvent?.location ?? self.location
            if e.type == .leftMouseDown { self.previous = (point,now) }
            else { self.sample(point,now:now) }
        }
    }

    private var location: CGPoint {
        let p = NSEvent.mouseLocation
        return CGPoint(x:p.x,y:CGDisplayBounds(CGMainDisplayID()).height-p.y)
    }
    func poll(_ now: Double) {
        guard NSEvent.pressedMouseButtons & 1 == 1 else { previous = nil; return }
        if now-lastEvent > 0.13 { sample(location,now:now) }
    }
    private func sample(_ point: CGPoint, now: Double) {
        defer { previous = (point,now) }
        guard let (old,time) = previous, old != point, now-time < 0.4 else { return }
        stroke?(old,point,now-time,now)
    }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; previous = nil
    }
    deinit { stop() }
}
