import AppKit

// All simulation coordinates are Quartz desktop points, with y increasing downward.
// A surface keeps its original frame even when a display boundary clips its ledge.
struct WindowRecord {
    let id: CGWindowID
    let frame: CGRect
    let level: Int
    let isDock: Bool
    var kind: SurfaceKind = .window
}

struct Ledge: Equatable {
    let id: CGWindowID
    let frame: CGRect
    let spans: [ClosedRange<CGFloat>]
    var kind: SurfaceKind = .window
    var bottomSpans: [ClosedRange<CGFloat>] = []
}

enum Surfaces {
    static let dockLevel = Int(CGWindowLevelForKey(.dockWindow))

    static func read(excluding ownPID: pid_t, dockPID: pid_t?, widgetPIDs: Set<pid_t> = []) -> [WindowRecord]? {
        guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        return rows.compactMap { row in
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let level = row[kCGWindowLayer as String] as? Int, (level >= 0 || widgetPIDs.contains(pid)),
                  let box = row[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: box as CFDictionary),
                  frame.width > 1, frame.height > 1,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.05 else { return nil }
            let widget = widgetPIDs.contains(pid) && level <= 0 && frame.width >= 80 && frame.height >= 80
                && frame.width <= 850 && frame.height <= 600
            if level < 0 && !widget { return nil }
            // Desktop widget hosts include an eight-point transparent gutter on each side.
            let visibleFrame = widget ? widgetCard(in: frame) : frame
            return WindowRecord(id: id, frame: visibleFrame, level: level, isDock: pid == dockPID, kind: widget ? .widget : .window)
        }
    }

    // Finder's 64-point desktop image box starts about 12 points above
    // the broad upper shoulder of the folder. Scale this inset with the icon.
    static func desktopIconFace(in image: CGRect) -> CGRect {
        let topPadding = min(image.width, image.height) * 3 / 16
        return CGRect(x: image.minX, y: image.minY + topPadding,
                      width: image.width, height: image.height - topPadding)
    }

    static func widgetCard(in host: CGRect) -> CGRect {
        host.insetBy(dx: 8, dy: 8)
    }

    // Reject full-display Dock backdrops, autohide slivers, and unrelated Dock windows.
    static func isDockRail(_ window: WindowRecord, on display: CGRect) -> Bool {
        let r = window.frame
        guard window.isDock, window.level == dockLevel, display.intersects(r) else { return false }
        let bottom = abs(r.maxY - display.maxY) <= 12 && (24...176).contains(r.height)
            && r.width > r.height * 1.8 && r.width <= display.width + 2
        let side = min(abs(r.minX - display.minX), abs(r.maxX - display.maxX)) <= 12
            && (24...176).contains(r.width) && r.height > r.width * 1.8 && r.height <= display.height + 2
        return (bottom || side) && display.intersection(r).height >= r.height - 2
            && display.intersection(r).width >= r.width - 2
    }

    static let groundID = CGWindowID.max
    static let menuID = CGWindowID.max - 1

    static func exposed(_ left: CGFloat, _ right: CGFloat, band: ClosedRange<CGFloat>, covers: [CGRect]) -> [ClosedRange<CGFloat>] {
        guard right - left >= 4 else { return [] }
        var spans = [left...right]
        for cover in covers where cover.maxY > band.lowerBound && cover.minY <= band.upperBound {
            spans = spans.flatMap { span -> [ClosedRange<CGFloat>] in
                if cover.maxX <= span.lowerBound || cover.minX >= span.upperBound { return [span] }
                var pieces: [ClosedRange<CGFloat>] = []
                if cover.minX - span.lowerBound >= 4 { pieces.append(span.lowerBound...cover.minX) }
                if span.upperBound - cover.maxX >= 4 { pieces.append(cover.maxX...span.upperBound) }
                return pieces
            }
        }
        return spans
    }

    static func ledges(in windows: [WindowRecord], on display: CGRect, landscape: Bool = false) -> [Ledge] {
        var front: [CGRect] = []
        var rails: [CGRect] = []
        var result: [Ledge] = []
        for window in windows where window.frame.intersects(display) {
            let r = window.frame
            let rail = isDockRail(window, on: display)
            if window.isDock && !rail { continue }
            if rail { rails.append(r) }
            if landscape, window.level == Int(CGWindowLevelForKey(.mainMenuWindow)),
               abs(r.minY-display.minY) < 2, r.width >= display.width*0.85, (16...80).contains(r.height),
               !result.contains(where: { $0.kind == .menuBar }) {
                let rim = CGRect(x:display.minX, y:r.maxY+4, width:display.width, height:1)
                result.append(Ledge(id:menuID, frame:rim, spans:[display.minX...display.maxX], kind:.menuBar))
            }
            defer { front.append(r) }
            let kind: SurfaceKind = rail ? .dock : window.kind
            guard (window.level == 0 && r.width >= 42 && r.height >= 24) || rail || kind == .widget || kind == .icon else { continue }
            // Leave the rounded shoulders of widget cards clear. Test only the
            // depth this cap can reach so the menu bar cannot hide a separate card.
            let inset: CGFloat = kind == .widget ? min(22, r.width / 6) : 6
            let clearance = kind == .widget || kind == .icon ? kind.capacity : 17
            let left = max(r.minX + inset, display.minX), right = min(r.maxX - inset, display.maxX)
            let top = r.minY > display.minY + 1 && r.minY < display.maxY
                ? exposed(left,right,band:(r.minY-clearance)...(r.minY+1),covers:front) : []
            let bottom = kind == .window && r.maxY < display.maxY && r.maxY > display.minY
                ? exposed(left,right,band:(r.maxY-1)...(r.maxY+36),covers:front) : []
            result.append(Ledge(id:window.id,frame:r,spans:top,kind:kind,bottomSpans:bottom))
        }
        if landscape {
            let floor = CGRect(x:display.minX, y:display.maxY-1, width:display.width, height:1)
            let spans = exposed(display.minX,display.maxX,band:(floor.minY-26)...floor.minY,covers:rails)
            result.append(Ledge(id:groundID,frame:floor,spans:spans,kind:.ground))
        }
        return result
    }
}
