import AppKit
import ApplicationServices

struct WindowItem: Identifiable {
    let id: CGWindowID
    let pid: pid_t
    let element: AXUIElement
    let title: String
    let appName: String
    let appIcon: NSImage?
    let isMinimized: Bool
    let isAppHidden: Bool
}

/// Lists windows (including minimized and hidden-app ones) via the
/// Accessibility API and keeps a Windows-style most-recently-used order.
@MainActor
final class WindowManager {
    static let shared = WindowManager()

    /// Most recent first.
    private var mru: [CGWindowID] = []
    private var observers: [pid_t: AXObserver] = [:]
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        // Global AX timeout: a hung app can't stall the switcher for long.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.2)
        let pruneTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { self.prune() }
        }
        pruneTimer.tolerance = 15
        mru = Array(zOrder().sorted { $0.value < $1.value }.map(\.key))

        for app in NSWorkspace.shared.runningApplications where Self.isCandidate(app) {
            observe(app.processIdentifier, attempt: 0)
        }
        if let front = NSWorkspace.shared.frontmostApplication {
            touchFocusedWindow(of: front.processIdentifier)
        }

        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                if Self.isCandidate(app) { self.observe(app.processIdentifier, attempt: 0) }
            }
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { self.unobserve(app.processIdentifier) }
        }
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { self.touchFocusedWindow(of: app.processIdentifier) }
        }
    }

    // MARK: Snapshot

    static func isCandidate(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && !app.isTerminated && app.processIdentifier != getpid()
    }

    private struct RawWindow {
        let id: CGWindowID
        let element: AXUIElement
        let title: String
        let isMinimized: Bool
    }

    /// All switchable windows in MRU order, optionally limited to one app.
    /// Apps are queried in parallel, so latency is bounded by the slowest app
    /// (itself capped by the AX messaging timeout), not the sum of all apps.
    func snapshot(onlyPid: pid_t? = nil) -> [WindowItem] {
        let apps = NSWorkspace.shared.runningApplications.filter {
            Self.isCandidate($0) && (onlyPid == nil || $0.processIdentifier == onlyPid)
        }
        let pids = apps.map(\.processIdentifier)
        var perApp = [[RawWindow]](repeating: [], count: pids.count)
        perApp.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer  // each index written by exactly one iteration
            DispatchQueue.concurrentPerform(iterations: pids.count) { i in
                out[i] = Self.windows(of: pids[i])
            }
        }

        var items: [WindowItem] = []
        for (app, windows) in zip(apps, perApp) where !windows.isEmpty {
            let appName = app.localizedName ?? "App"
            let icon = app.icon
            let hidden = app.isHidden
            for w in windows {
                items.append(WindowItem(
                    id: w.id, pid: app.processIdentifier, element: w.element,
                    title: w.title.isEmpty ? appName : w.title,
                    appName: appName, appIcon: icon,
                    isMinimized: w.isMinimized, isAppHidden: hidden
                ))
            }
        }
        return ordered(items)
    }

    /// One app's standard windows. Thread-safe; one IPC per window for attributes.
    nonisolated private static func windows(of pid: pid_t) -> [RawWindow] {
        let axApp = AXUIElementCreateApplication(pid)
        let attrs = [kAXSubroleAttribute, kAXTitleAttribute, kAXMinimizedAttribute] as CFArray
        return axApp.elements(kAXWindowsAttribute).compactMap { window in
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(window, attrs, [], &values) == .success,
                  let v = values as? [Any], v.count == 3 else { return nil }
            let subrole = v[0] as? String
            guard subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole,
                  let id = window.windowID else { return nil }
            return RawWindow(id: id, element: window, title: v[1] as? String ?? "",
                             isMinimized: v[2] as? Bool ?? false)
        }
    }

    /// Drops MRU entries and thumbnails of windows that no longer exist.
    func prune() {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        var alive = Set<CGWindowID>()
        for info in list {
            if let id = info[kCGWindowNumber as String] as? CGWindowID { alive.insert(id) }
        }
        guard !alive.isEmpty else { return }
        mru.removeAll { !alive.contains($0) }
        Thumbnailer.shared.retain(only: alive)
    }

    /// MRU order, but windows currently on screen follow the real z-order
    /// (covers focus changes we missed). Minimized windows keep their MRU slot.
    private func ordered(_ items: [WindowItem]) -> [WindowItem] {
        let z = zOrder()
        var byId: [CGWindowID: WindowItem] = [:]
        for item in items where byId[item.id] == nil { byId[item.id] = item }

        var seq = mru.filter { byId[$0] != nil }
        let known = Set(seq)
        let unknown = byId.values.filter { !known.contains($0.id) }
        seq += unknown.filter { z[$0.id] != nil }.sorted { z[$0.id]! < z[$1.id]! }.map(\.id)
        seq += unknown.filter { z[$0.id] == nil }.map(\.id)

        let slots = seq.indices.filter { z[seq[$0]] != nil }
        let visible = slots.map { seq[$0] }.sorted { z[$0]! < z[$1]! }
        for (slot, id) in zip(slots, visible) { seq[slot] = id }

        let seen = Set(seq)
        mru = seq + mru.filter { !seen.contains($0) }
        return seq.compactMap { byId[$0] }
    }

    /// Front-to-back index of normal-layer windows that are ordered in on this Space.
    private func zOrder() -> [CGWindowID: Int] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var result: [CGWindowID: Int] = [:]
        var i = 0
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            if let id = info[kCGWindowNumber as String] as? CGWindowID {
                result[id] = i
                i += 1
            }
        }
        return result
    }

    // MARK: MRU tracking

    func touch(_ id: CGWindowID) {
        mru.removeAll { $0 == id }
        mru.insert(id, at: 0)
    }

    /// Like Windows: minimizing a window drops it to the end of the list.
    func sendToBack(_ id: CGWindowID) {
        mru.removeAll { $0 == id }
        mru.append(id)
    }

    func touchFocusedWindow(of pid: pid_t) {
        let axApp = AXUIElementCreateApplication(pid)
        if let w = axApp.element(kAXFocusedWindowAttribute), let id = w.windowID,
           w.bool(kAXMinimizedAttribute) != true {
            touch(id)
        }
    }

    private func observe(_ pid: pid_t, attempt: Int) {
        guard observers[pid] == nil else { return }
        var observer: AXObserver?
        guard AXObserverCreate(pid, axCallback, &observer) == .success, let observer else { return }
        let axApp = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications = [
            kAXFocusedWindowChangedNotification,
            kAXMainWindowChangedNotification,
            kAXWindowMiniaturizedNotification,
        ]
        let results = notifications.map { AXObserverAddNotification(observer, axApp, $0 as CFString, refcon) }
        if results.allSatisfy({ $0 != .success && $0 != .notificationAlreadyRegistered }) {
            // Freshly launched apps often aren't AX-ready yet.
            if attempt < 6 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 * Double(attempt + 1)) {
                    self.observe(pid, attempt: attempt + 1)
                }
            }
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[pid] = observer
    }

    private func unobserve(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    fileprivate func handle(notification: String, element: AXUIElement) {
        switch notification {
        case kAXWindowMiniaturizedNotification:
            if let id = element.windowID { sendToBack(id) }
        default:
            guard let pid = element.pid,
                  pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
            touchFocusedWindow(of: pid)
            Thumbnailer.shared.captureFrontWindowSoon()
        }
    }

    // MARK: Focus

    func focus(_ item: WindowItem) {
        let app = NSRunningApplication(processIdentifier: item.pid)
        if item.isAppHidden { app?.unhide() }
        if item.isMinimized { item.element.set(kAXMinimizedAttribute, false) }

        if !SkyLight.focus(pid: item.pid, windowID: item.id) {
            app?.activate()
        }
        AXUIElementPerformAction(item.element, kAXRaiseAction as CFString)
        item.element.set(kAXMainAttribute, true)
        touch(item.id)
    }
}

private let axCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let manager = Unmanaged<WindowManager>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    MainActor.assumeIsolated {
        manager.handle(notification: name, element: element)
    }
}
