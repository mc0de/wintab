import AppKit
import ServiceManagement

@main
enum Main {
    static func main() {
        MainActor.assumeIsolated {
            if CommandLine.arguments.contains("--bench") { return bench() }
            if let i = CommandLine.arguments.firstIndex(of: "--login-item") {
                return setLoginItem(CommandLine.arguments.dropFirst(i + 1).first == "on")
            }
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) { app.run() }
        }
    }
}

/// `WinTab --login-item on|off`: toggles launch at login (same as the menu item).
private func setLoginItem(_ on: Bool) {
    let service = SMAppService.mainApp
    do {
        if on { try service.register() } else { try service.unregister() }
    } catch {
        print("login item: \(error.localizedDescription)")
    }
    print("login item status: \(service.status == .enabled ? "enabled" : "not enabled (\(service.status.rawValue))")")
}

/// `WinTab --bench`: times window enumeration (needs Accessibility for the calling terminal).
@MainActor
private func bench() {
    guard AXIsProcessTrusted() else { return print("bench: no Accessibility permission") }
    let manager = WindowManager.shared
    var times: [Double] = []
    var count = 0
    for _ in 0..<20 {
        let t = CFAbsoluteTimeGetCurrent()
        count = manager.snapshot().count
        times.append((CFAbsoluteTimeGetCurrent() - t) * 1000)
    }
    times.sort()
    print(String(format: "bench: %d windows, snapshot median %.1f ms, p90 %.1f ms, max %.1f ms",
                 count, times[10], times[18], times[19]))
    for w in manager.snapshot() { print("  \(w.isMinimized ? "[min] " : "")\(w.appName): \(w.title)") }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let switcher = Switcher()
    private lazy var hotkeys = HotkeyTap(switcher: switcher)
    private var statusItem: NSStatusItem!
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "WinTab")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Only one system prompt at launch: two at once can wedge the TCC prompt UI.
        // Screen Recording is requested from the menu.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) {
            startEngine()
        } else {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard AXIsProcessTrusted() else { return }
                    self.permissionTimer?.invalidate()
                    self.startEngine()
                }
            }
        }
    }

    private func startEngine() {
        WindowManager.shared.start()
        Thumbnailer.shared.start()
        switcher.prewarm()
        let tap = hotkeys
        switcher.onSessionEnd = { tap.endSession() }
        if !hotkeys.start() {
            NSLog("WinTab: failed to create event tap")
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let ax = AXIsProcessTrusted()
        let sc = CGPreflightScreenCaptureAccess()

        let header = NSMenuItem(title: hotkeys.isRunning ? "WinTab is active" : "WinTab is not active", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        menu.addItem(item(ax ? "Accessibility: granted" : "Grant Accessibility…",
                          #selector(openAccessibility), enabled: !ax))
        menu.addItem(item(sc ? "Screen Recording: granted" : "Grant Screen Recording (thumbnails)…",
                          #selector(openScreenRecording), enabled: !sc))
        menu.addItem(.separator())

        let login = item("Launch at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item("Quit WinTab", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, enabled: Bool = true, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: key)
        i.target = self
        i.isEnabled = enabled
        return i
    }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func openScreenRecording() {
        CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSLog("WinTab: login item toggle failed: \(error)")
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
