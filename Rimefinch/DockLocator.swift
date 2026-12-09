import AppKit
import ApplicationServices

// Use a reserved screen edge to establish visibility and the Dock item's AX
// frames to establish its length. Either source on its own can describe a hidden Dock.
struct DockReservation {
    let display: CGRect
    let usable: CGRect

    func rail(around items: [CGRect]) -> CGRect? {
        let d = display
        let bottom = d.maxY - usable.maxY
        let left = usable.minX - d.minX
        let right = d.maxX - usable.maxX
        let anchor: CGRect
        if (24...176).contains(bottom) {
            anchor = CGRect(x: d.minX, y: usable.maxY, width: d.width, height: bottom)
        } else if (24...176).contains(left) {
            anchor = CGRect(x: d.minX, y: d.minY, width: left, height: d.height)
        } else if (24...176).contains(right) {
            anchor = CGRect(x: usable.maxX, y: d.minY, width: right, height: d.height)
        } else { return nil }
        let tiles = items.filter { r in
            anchor.contains(CGPoint(x: r.midX, y: r.midY)) && r.width >= 8 && r.height >= 8
                && r.width < 210 && r.height < 210
        }
        guard tiles.count >= 2 else { return nil }
        let extent = tiles.reduce(CGRect.null) { $0.union($1) }
        if anchor.width > anchor.height {
            return anchor.intersection(CGRect(x: extent.minX - 5, y: anchor.minY, width: extent.width + 10, height: anchor.height))
        }
        return anchor.intersection(CGRect(x: anchor.minX, y: extent.minY - 5, width: anchor.width, height: extent.height + 10))
    }
}

final class DockLocator {
    private let queue = DispatchQueue(label: "studio.rimefinch.dock", qos: .utility)
    private var pending = false
    private var lastRead: Double = -.infinity
    private var generation = 0
    private(set) var tiles: [CGRect] = []

    func reset() {
        generation += 1
        tiles = []
        lastRead = -.infinity
    }

    func refresh(pid: pid_t, now: Double) {
        guard !pending, now - lastRead >= 1.5 else { return }
        lastRead = now
        pending = true
        let generation = generation
        queue.async {
            let frames = Self.readTiles(pid)
            DispatchQueue.main.async {
                self.pending = false
                if self.generation == generation { self.tiles = frames }
            }
        }
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success
        else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private static func readTiles(_ pid: pid_t) -> [CGRect] {
        let dock = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(dock, 0.08)
        for list in children(of: dock) {
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(list, kAXRoleAttribute as CFString, &role) == .success,
                  role as? String == kAXListRole else { continue }
            return children(of: list).prefix(160).compactMap { tile in
                var values: CFArray?
                let keys = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute] as CFArray
                guard AXUIElementCopyMultipleAttributeValues(tile, keys, [], &values) == .success,
                      let values = values as? [AnyObject], values.count == 3,
                      values[0] as? String == kAXDockItemRole,
                      CFGetTypeID(values[1]) == AXValueGetTypeID(),
                      CFGetTypeID(values[2]) == AXValueGetTypeID() else { return nil }
                var origin = CGPoint.zero
                var size = CGSize.zero
                guard AXValueGetValue(values[1] as! AXValue, .cgPoint, &origin),
                      AXValueGetValue(values[2] as! AXValue, .cgSize, &size) else { return nil }
                return CGRect(origin: origin, size: size)
            }
        }
        return []
    }
}
