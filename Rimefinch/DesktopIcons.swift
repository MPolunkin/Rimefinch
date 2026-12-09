import AppKit
import ApplicationServices

// Finder exposes the Desktop as a scroll area under its AX application. Ordinary
// Finder windows are deliberately excluded. No filenames, paths or file contents are read.
final class DesktopIcons {
    private let queue = DispatchQueue(label:"studio.rimefinch.icons", qos:.utility)
    private var busy = false
    private var lastRead: Double = -.infinity
    private var generation = 0
    private var nextID: CGWindowID = 0xe0000000
    private(set) var records: [WindowRecord] = []

    func reset() { generation += 1; records = []; lastRead = -.infinity }

    func refresh(_ now: Double) {
        guard !busy, now-lastRead > 1.2,
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first?.processIdentifier else { return }
        busy = true
        lastRead = now
        let token = generation
        queue.async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app,0.08)
            var frames = Set<CGRect>()
            var visits = 0
            func attribute(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
                var v: CFTypeRef?
                return AXUIElementCopyAttributeValue(e,key as CFString,&v) == .success ? v : nil
            }
            func walk(_ e: AXUIElement, _ depth: Int, _ inDesktop: Bool) {
                guard depth <= 6, visits < 1024 else { return }
                visits += 1
                let role = attribute(e,kAXRoleAttribute) as? String ?? ""
                if [kAXMenuBarRole,kAXMenuRole,kAXMenuBarItemRole,kAXToolbarRole].contains(role) { return }
                if role == kAXWindowRole && (attribute(e,kAXSubroleAttribute) as? String) != "AXDesktop" { return }
                let desktop = inDesktop || role == kAXScrollAreaRole || role == "AXDesktop"
                if desktop && [kAXImageRole, kAXButtonRole, "AXStack"].contains(role) {
                    guard let pos = attribute(e,kAXPositionAttribute), let sz = attribute(e,kAXSizeAttribute),
                          CFGetTypeID(pos)==AXValueGetTypeID(), CFGetTypeID(sz)==AXValueGetTypeID() else { return }
                    var p = CGPoint.zero, size = CGSize.zero
                    guard AXValueGetValue(pos as! AXValue,.cgPoint,&p), AXValueGetValue(sz as! AXValue,.cgSize,&size),
                          (16...256).contains(size.width), (16...256).contains(size.height) else { return }
                    frames.insert(Surfaces.desktopIconFace(in: CGRect(origin: p, size: size)))
                    return
                }
                for child in attribute(e,kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                    walk(child,depth+1,desktop)
                }
            }
            walk(app,0,false)
            let snapshot = frames
            DispatchQueue.main.async {
                self.busy = false
                guard token == self.generation else { return }
                // Finder can recreate AX objects between polls. A stationary icon
                // keeps its snow even when its accessibility object changes.
                let oldIDs = Dictionary(uniqueKeysWithValues: self.records.map { ($0.frame, $0.id) })
                self.records = snapshot.map { frame in
                    let id: CGWindowID
                    if let existing = oldIDs[frame] {
                        id = existing
                    } else {
                        id = self.nextID
                        self.nextID = 0xe0000000 | ((self.nextID &+ 1) & 0x0fffffff)
                    }
                    return WindowRecord(id: id, frame: frame, level: -1, isDock: false, kind: .icon)
                }
            }
        }
    }
}
