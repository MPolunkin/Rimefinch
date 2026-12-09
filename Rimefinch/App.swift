import AppKit
import SwiftUI
import Combine
import ServiceManagement
import QuartzCore

@main
enum Rimefinch {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let conditions = Conditions()
    private var status: NSStatusItem!
    private var controls: ControlsPanel!
    private var sessions: [CGDirectDisplayID: SnowScene] = [:]
    private var timer: Timer?
    private var lastTick: Double = 0
    private var sleeping = false
    private var sessionActive = true
    private var subscription: AnyCancellable?
    private var dockPID: pid_t?
    private let locator = DockLocator()
    private let icons = DesktopIcons()
    private let pointer = SnowPointer()
    private var widgetPIDs: Set<pid_t> = []
    private var reservations: [CGDirectDisplayID: DockReservation] = [:]
    private var lastTrustCheck: Double = -.infinity

    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = status.button {
            button.image = finchMark()
            button.toolTip = "Rimefinch"
            button.setAccessibilityLabel("Rimefinch")
            button.target = self
            button.action = #selector(toggleControls)
        }
        controls = ControlsPanel(content: FieldControls(
            conditions:conditions, locateDock:{ [weak self] in self?.allowDockDetection() },
            sendPlow:{ [weak self] in self?.sendActor(plow:true) },
            buildSnowman:{ [weak self] in self?.sendActor(plow:false) },
            login:{ [weak self] in self?.setLogin($0) }, quit:{ NSApp.terminate(nil) }))
        pointer.stroke = { [weak self] a,b,seconds,now in
            guard let self, self.timer != nil, self.conditions.options.pushing, !self.controls.isVisible else { return }
            for scene in self.sessions.values {
                scene.push(from:a,to:b,seconds:seconds,now:now)
            }
        }
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu(title: "Rimefinch")
        let show = appMenu.addItem(withTitle: "Show Snowfall Controls", action: #selector(showControls), keyEquivalent: ",")
        show.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Rimefinch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
        let center = NSWorkspace.shared.notificationCenter
        for note in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            center.addObserver(self, selector: #selector(sleepDisplays), name: note, object: nil)
        }
        for note in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            center.addObserver(self, selector: #selector(wakeDisplays), name: note, object: nil)
        }
        center.addObserver(self, selector: #selector(leaveSession), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(enterSession), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(workspaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(dockChanged), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        findDock()
        rebuildDisplays()
        subscription = conditions.$paused.removeDuplicates().sink { [weak self] paused in
            self?.schedule(paused: paused)
        }
    }

    @objc private func toggleControls() {
        if controls.isVisible {
            controls.dismiss()
        } else {
            showControls()
        }
    }

    @objc private func showControls() {
        guard let button = status.button else { return }
        updateTrust()
        syncLogin()
        controls.show(below: button)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showControls()
        return false
    }

    private func sendActor(plow: Bool) {
        guard !conditions.paused else { return }
        let pointer = NSEvent.mouseLocation
        let available = sessions.values.filter { plow ? $0.actors.hasRoute : $0.actors.canBuild }
        let occupied = sessions.values.first { $0.actors.snowmanCount > 0 }
        let preferred = available.first { $0.actors.onDock }
            ?? available.first { $0.panel.frame.contains(pointer) }
            ?? available.first
        if plow {
            preferred?.requestPlow = true
        } else {
            // Keep both visitors together even if the menu moves to another monitor.
            guard conditions.options.snowman, let scene = occupied ?? preferred else { return }
            scene.actors.buildSnowman()
            updateBuildControl()
            if scene.actors.canBuild { return }
        }
        controls.dismiss()
    }

    private func updateBuildControl() {
        let count = sessions.values.reduce(0) { $0 + $1.actors.snowmanCount }
        let ready = count < 2 && sessions.values.contains { $0.actors.canBuild }
        if conditions.snowmanCount != count { conditions.snowmanCount = count }
        if conditions.canBuild != ready { conditions.canBuild = ready }
    }

    private func syncLogin() {
        let status = SMAppService.mainApp.status
        conditions.loginEnabled = status == .enabled || status == .requiresApproval
        conditions.loginNeedsApproval = status == .requiresApproval
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            conditions.loginError = nil
        } catch {
            conditions.loginError = "macOS could not change this login item. " + error.localizedDescription
        }
        syncLogin()
    }

    private func updateTrust() {
        let trusted = AXIsProcessTrusted()
        if conditions.dockAuthorized != trusted { conditions.dockAuthorized = trusted }
        lastTrustCheck = CACurrentMediaTime()
    }

    private func allowDockDetection() {
        let alert = NSAlert()
        alert.messageText = "Locate desktop icons and the Dock"
        alert.informativeText = "Rimefinch can use Accessibility to find Finder’s desktop icons and the Dock’s visible edge. It reads their positions so snow can settle there. You can already push snow and run the plow along the screen edge."
        alert.addButton(withTitle: "Request Access")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        updateTrust()
    }

    @objc private func dockChanged(_ note: Notification) {
        refreshWidgetOwners()
        if (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.dock" { findDock() }
    }

    private func refreshWidgetOwners() {
        let owners = ["com.apple.notificationcenterui","com.apple.WindowManager","com.apple.WidgetKit.WidgetRenderer"]
        widgetPIDs = Set(owners.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier:$0) }.map(\.processIdentifier))
    }

    private func findDock() {
        locator.reset()
        refreshWidgetOwners()
        dockPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
    }

    @objc private func sleepDisplays() { sleeping = true; schedule(paused: conditions.paused) }
    @objc private func wakeDisplays() { sleeping = false; rebuildDisplays() }
    @objc private func leaveSession() { sessionActive = false; schedule(paused: conditions.paused) }
    @objc private func enterSession() { sessionActive = true; rebuildDisplays() }
    @objc private func workspaceChanged() { controls?.dismiss(); rebuildDisplays() }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        controls?.dismiss()
        rebuildDisplays()
    }

    private func rebuildDisplays() {
        timer?.invalidate()
        for scene in sessions.values { scene.clear(); scene.panel.close() }
        sessions.removeAll()
        reservations.removeAll()
        icons.reset()
        locator.reset()
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  CGDisplayIsAsleep(id) == 0, CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay else { continue }
            let bounds = CGDisplayBounds(id)
            guard !bounds.isEmpty else { continue }
            sessions[id] = SnowScene(screen: screen, bounds: bounds)
            let visible = screen.visibleFrame
            let usable = CGRect(x: bounds.minX + visible.minX - screen.frame.minX,
                                y: bounds.minY + screen.frame.maxY - visible.maxY,
                                width: visible.width, height: visible.height)
            reservations[id] = DockReservation(display: bounds, usable: usable)
        }
        schedule(paused: conditions.paused)
    }

    private func schedule(paused: Bool) {
        timer?.invalidate()
        timer = nil
        guard !paused, !sleeping, sessionActive, !sessions.isEmpty else {
            pointer.stop()
            for scene in sessions.values { scene.clear() }
            updateBuildControl()
            return
        }
        for scene in sessions.values { scene.panel.orderFrontRegardless() }
        lastTick = CACurrentMediaTime()
        tick()
        let pulse = Timer(timeInterval: 0.125, repeats: true) { [weak self] _ in self?.tick() }
        pulse.tolerance = 0.018
        RunLoop.main.add(pulse, forMode: .common)
        timer = pulse
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let elapsed = min(0.35, max(0, now - lastTick))
        lastTick = now
        if now - lastTrustCheck >= 5 { updateTrust() }
        if conditions.options.pushing { pointer.start(); pointer.poll(now) } else { pointer.stop() }
        let readIcons = conditions.dockAuthorized && conditions.options.surfaces.contains(.icon)
        if readIcons { icons.refresh(now) }
        var windows = Surfaces.read(excluding: ProcessInfo.processInfo.processIdentifier, dockPID: dockPID, widgetPIDs:widgetPIDs)
        if readIcons { windows?.append(contentsOf: icons.records) }
        let iconCount = readIcons ? icons.records.count : 0
        let widgetCount = windows?.filter { $0.kind == .widget }.count ?? 0
        if conditions.iconCount != iconCount { conditions.iconCount = iconCount }
        if conditions.widgetCount != widgetCount { conditions.widgetCount = widgetCount }
        var detected = false
        for (id, scene) in sessions {
            var records = windows
            if windows?.contains(where: { Surfaces.isDockRail($0, on: scene.display) }) == true {
                detected = true
            } else if let pid = dockPID, conditions.dockAuthorized, let source = windows,
                      let reservation = reservations[id] {
                locator.refresh(pid: pid, now: now)
                if let rail = reservation.rail(around: locator.tiles) {
                    // Use the real Dock's stacking position and identity, even when its
                    // reported window covers the whole display.
                    if let index = source.firstIndex(where: {
                        $0.isDock && $0.level == Surfaces.dockLevel && $0.frame.intersects(scene.display)
                    }) {
                        records?[index] = WindowRecord(id: source[index].id, frame: rail,
                                                       level: Surfaces.dockLevel, isDock: true)
                        detected = true
                    }
                }
            }
            scene.step(windows: records, intensity: conditions.intensity, now: now, elapsed: elapsed, options: conditions.options)
        }
        updateBuildControl()
        let ready = sessions.values.contains { $0.actors.hasRoute }
        if conditions.routeReady != ready { conditions.routeReady = ready }
        let onDock = sessions.values.contains { $0.actors.onDock }
        if conditions.dockRoute != onDock { conditions.dockRoute = onDock }
        if conditions.dockDetected != detected { conditions.dockDetected = detected }
    }

    private func finchMark() -> NSImage {
        let icon = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            NSColor.black.setFill()
            let p = NSBezierPath()
            p.move(to: CGPoint(x: 1, y: 14))
            p.line(to: CGPoint(x: 5.8, y: 9))
            p.curve(to: CGPoint(x: 12, y: 5.5), controlPoint1: CGPoint(x: 7, y: 7.2), controlPoint2: CGPoint(x: 10, y: 8))
            p.curve(to: CGPoint(x: 17.2, y: 5), controlPoint1: CGPoint(x: 12.5, y: 1.5), controlPoint2: CGPoint(x: 17, y: 2))
            p.line(to: CGPoint(x: 20, y: 6))
            p.line(to: CGPoint(x: 17, y: 7.4))
            p.curve(to: CGPoint(x: 5.5, y: 12.6), controlPoint1: CGPoint(x: 16.6, y: 13), controlPoint2: CGPoint(x: 10.4, y: 16))
            p.line(to: CGPoint(x: 1, y: 15.5))
            p.close()
            p.fill()
            let perch = NSBezierPath()
            perch.move(to: CGPoint(x: 6, y: 16.8))
            perch.line(to: CGPoint(x: 17, y: 14.5))
            perch.lineWidth = 1.4
            NSColor.black.setStroke()
            perch.stroke()
            return true
        }
        icon.isTemplate = true
        return icon
    }
}
