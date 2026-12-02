import AppKit

/// Intercepts ⌘Tab / ⌘` before the Dock sees them, and drives the switcher
/// while it is open. Needs Accessibility permission.
///
/// The tap runs on its own high-priority thread so system-wide typing never
/// waits on WinTab's main thread. The callback only flips a flag and forwards
/// actions to the main thread (FIFO, so their order is preserved).
final class HotkeyTap: @unchecked Sendable {
    private enum Key {
        static let tab: Int64 = 48
        static let grave: Int64 = 50
        static let escape: Int64 = 53
        static let returnKey: Int64 = 36
        static let enter: Int64 = 76
        static let left: Int64 = 123
        static let right: Int64 = 124
        static let down: Int64 = 125
        static let up: Int64 = 126
    }

    private let switcher: Switcher
    private let lock = NSLock()
    private var tap: CFMachPort?          // guarded by lock
    private var sessionActive = false     // guarded by lock
    /// Keys whose keyDown we swallowed; swallow their keyUp too. Tap thread only.
    private var swallowedKeys = Set<Int64>()

    init(switcher: Switcher) { self.switcher = switcher }

    var isRunning: Bool {
        lock.withLock { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    }

    /// Called from the main thread when the switcher closes on its own (click, nothing to show).
    func endSession() {
        lock.withLock { sessionActive = false }
    }

    @discardableResult
    func start() -> Bool {
        if lock.withLock({ tap != nil }) { return true }
        let ready = DispatchSemaphore(value: 0)
        var ok = false
        let thread = Thread { [self] in
            let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.keyUp.rawValue)
                | (1 << CGEventType.flagsChanged.rawValue)
            let created = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: tapCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
            lock.withLock { tap = created }
            ok = created != nil
            ready.signal()
            guard let created else { return }
            let source = CFMachPortCreateRunLoopSource(nil, created, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: created, enable: true)
            CFRunLoopRun()
        }
        thread.name = "WinTab.EventTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return ok
    }

    private func onMain(_ action: @escaping @MainActor (Switcher) -> Void) {
        let switcher = self.switcher
        DispatchQueue.main.async { MainActor.assumeIsolated { action(switcher) } }
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap = lock.withLock({ tap }) { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass

        case .flagsChanged:
            if !event.flags.contains(.maskCommand) {
                let wasActive = lock.withLock { () -> Bool in
                    defer { sessionActive = false }
                    return sessionActive
                }
                if wasActive { onMain { $0.commit() } }
            }
            return pass

        case .keyUp:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            return swallowedKeys.remove(code) != nil ? nil : pass

        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let plainCmd = flags.contains(.maskCommand)
                && !flags.contains(.maskControl) && !flags.contains(.maskAlternate)
            let reverse = flags.contains(.maskShift)

            if plainCmd && (code == Key.tab || code == Key.grave) {
                let wasActive = lock.withLock { () -> Bool in
                    defer { sessionActive = true }
                    return sessionActive
                }
                swallowedKeys.insert(code)
                if wasActive {
                    onMain { $0.step(reverse ? -1 : 1) }
                } else {
                    let appOnly = code == Key.grave
                    onMain { $0.open(appOnly: appOnly, reverse: reverse) }
                }
                return nil
            }

            guard lock.withLock({ sessionActive }) else { return pass }

            switch code {
            case Key.escape:
                endSession()
                onMain { $0.cancel() }
            case Key.returnKey, Key.enter:
                endSession()
                onMain { $0.commit() }
            case Key.left, Key.up: onMain { $0.step(-1) }
            case Key.right, Key.down: onMain { $0.step(1) }
            default: break
            }
            // While the switcher is up, keystrokes never leak to the app underneath.
            swallowedKeys.insert(code)
            return nil

        default:
            return pass
        }
    }
}

private func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<HotkeyTap>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
}
