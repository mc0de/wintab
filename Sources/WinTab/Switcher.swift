import AppKit
import SwiftUI

@MainActor
final class SwitcherModel: ObservableObject {
    @Published var items: [WindowItem] = []
    @Published var selected = 0
    @Published var thumbs: [CGWindowID: CGImage] = [:]
    @Published var columns = 1
    @Published var scale: CGFloat = 1
}

enum Layout {
    static let tileWidth: CGFloat = 232
    static let tileHeight: CGFloat = 184
    static let spacing: CGFloat = 8
    static let padding: CGFloat = 18
}

@MainActor
final class Switcher {
    let model = SwitcherModel()
    private lazy var panel = SwitcherPanel(model: model) { [weak self] index in
        guard let self else { return }
        self.model.selected = index
        self.onSessionEnd()
        self.commit()
    }
    private(set) var isActive = false
    private var pendingShow: DispatchWorkItem?
    /// Tells the key tap the switcher closed on its own (click, nothing to show).
    var onSessionEnd: () -> Void = {}

    /// Builds the panel and its SwiftUI tree up front so the first ⌘Tab is fast.
    func prewarm() {
        panel.setFrame(.zero, display: false)
        _ = WindowManager.shared.snapshot() // the first AX round-trips to each app are the slow ones
    }

    /// Opens with the previous window selected (or the last one when reversing).
    func open(appOnly: Bool, reverse: Bool) {
        if isActive { close() }
        var pid: pid_t?
        if appOnly {
            guard let front = NSWorkspace.shared.frontmostApplication else { return onSessionEnd() }
            pid = front.processIdentifier
        }
        let items = WindowManager.shared.snapshot(onlyPid: pid)
        guard !items.isEmpty else { return onSessionEnd() }

        model.items = items
        model.selected = items.count > 1 ? (reverse ? items.count - 1 : 1) : 0
        let cache = Thumbnailer.shared.cache
        model.thumbs = Dictionary(uniqueKeysWithValues: items.compactMap { item in cache[item.id].map { (item.id, $0) } })
        isActive = true

        // A quick ⌘Tab tap switches without flashing the UI, like Windows.
        let work = DispatchWorkItem { [weak self] in self?.show() }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func step(_ delta: Int) {
        guard isActive, !model.items.isEmpty else { return }
        let n = model.items.count
        model.selected = ((model.selected + delta) % n + n) % n
    }

    func commit() {
        guard isActive else { return }
        let item = model.items.indices.contains(model.selected) ? model.items[model.selected] : nil
        close()
        if let item { WindowManager.shared.focus(item) }
    }

    func cancel() {
        guard isActive else { return }
        close()
    }

    private func close() {
        isActive = false
        pendingShow?.cancel()
        pendingShow = nil
        panel.orderOut(nil)
    }

    private func show() {
        guard isActive else { return }
        // Safety net: if ⌘ is already up (a release we never saw), don't leave the panel stuck.
        guard CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) else {
            onSessionEnd()
            return commit()
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let size = fit(count: model.items.count, in: screen.visibleFrame.size)
        let f = screen.visibleFrame
        panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()

        let visible = model.items.filter { !$0.isMinimized && !$0.isAppHidden }.map(\.id)
        Thumbnailer.shared.capture(visible) { [weak self] batch in
            guard let self, self.isActive else { return }
            self.model.thumbs.merge(batch) { _, new in new }
        }
    }

    /// Chooses columns and tile scale so every window fits on screen.
    private func fit(count: Int, in available: CGSize) -> CGSize {
        let maxW = available.width * 0.92, maxH = available.height * 0.88
        var scale: CGFloat = 1
        while true {
            let tw = Layout.tileWidth * scale, th = Layout.tileHeight * scale
            let cols = max(1, min(count, Int((maxW - 2 * Layout.padding + Layout.spacing) / (tw + Layout.spacing))))
            let rows = Int(ceil(Double(count) / Double(cols)))
            let w = CGFloat(cols) * tw + CGFloat(cols - 1) * Layout.spacing + 2 * Layout.padding
            let h = CGFloat(rows) * th + CGFloat(rows - 1) * Layout.spacing + 2 * Layout.padding
            if h <= maxH || scale <= 0.35 {
                model.columns = cols
                model.scale = scale
                return CGSize(width: w, height: h)
            }
            scale *= 0.9
        }
    }
}

final class SwitcherPanel: NSPanel {
    init(model: SwitcherModel, onClick: @escaping (Int) -> Void) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        contentView = NSHostingView(rootView: SwitcherView(model: model, onClick: onClick))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    let onClick: (Int) -> Void

    var body: some View {
        let cols = max(1, model.columns)
        let rows = stride(from: 0, to: model.items.count, by: cols).map { start in
            Array(start..<min(start + cols, model.items.count))
        }
        VStack(spacing: Layout.spacing) {
            ForEach(rows, id: \.first) { row in
                HStack(spacing: Layout.spacing) {
                    ForEach(row, id: \.self) { index in
                        Tile(item: model.items[index],
                             thumb: model.thumbs[model.items[index].id],
                             selected: index == model.selected,
                             scale: model.scale)
                            .contentShape(Rectangle())
                            .onTapGesture { onClick(index) }
                    }
                }
            }
        }
        .padding(Layout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffect())
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
    }
}

struct Tile: View {
    let item: WindowItem
    let thumb: CGImage?
    let selected: Bool
    let scale: CGFloat

    var body: some View {
        let w = Layout.tileWidth * scale, h = Layout.tileHeight * scale
        VStack(spacing: 6 * scale) {
            HStack(spacing: 6 * scale) {
                if let icon = item.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 18 * scale, height: 18 * scale)
                }
                Text(item.title)
                    .font(.system(size: 12 * max(scale, 0.8)))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                if item.isMinimized {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 11 * max(scale, 0.8)))
                        .foregroundStyle(.secondary)
                        .help("Minimized")
                }
            }
            ZStack {
                if let thumb {
                    Image(decorative: thumb, scale: 2)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .opacity(item.isMinimized ? 0.6 : 1)
                } else if let icon = item.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 72 * scale, height: 72 * scale)
                        .opacity(item.isMinimized ? 0.6 : 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(8 * scale)
        .frame(width: w, height: h)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.white.opacity(0.16) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
        )
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
