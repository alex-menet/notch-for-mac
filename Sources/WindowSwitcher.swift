import Cocoa
import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// Cmd+Tab with window previews (instead of the macOS row of icons).
//
//   Cmd+Tab        next window          Cmd+Shift+Tab   previous window
//   ← / →          move                 Esc             cancel
//   release Cmd    switch to the selected window (or click a preview)
// ─────────────────────────────────────────────────────────────────────────────

final class SwitcherModel: ObservableObject {
    @Published var windows: [WindowInfo] = []
    @Published var selection = 0
}

final class WindowSwitcher {
    static let shared = WindowSwitcher()

    let model = SwitcherModel()
    private(set) var isActive = false
    private var showWork: DispatchWorkItem?
    private var safetyTimer: Timer?
    private var startedAt = Date()

    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.contentView = FirstClickHostingView(rootView: SwitcherView(model: model))
        return panel
    }()

    /// Cmd+Tab pressed (again).
    func step(backwards: Bool) {
        if !isActive { begin() }
        let count = model.windows.count
        guard count > 0 else { return }
        model.selection = (model.selection + (backwards ? -1 : 1) + count) % count
    }

    private func begin() {
        isActive = true
        startedAt = Date()
        // Safety net: if the Cmd release was missed, never leave the full-screen
        // panel up (it would catch every click). Checked 10 times a second.
        safetyTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, self.isActive else { return }
            let commandHeld = CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
            if !commandHeld { self.commit() }
            else if Date().timeIntervalSince(self.startedAt) > 30 { self.cancel() }
        }
        RunLoop.main.add(timer, forMode: .common)
        safetyTimer = timer
        let catalog = WindowCatalog.shared
        var list = catalog.visibleWindows()
        if Prefs.switcherIncludeHiddenApps {
            list += catalog.appsWithoutVisibleWindows(excluding: Set(list.map(\.pid)))
        }
        model.windows = list
        model.selection = 0 // step() then moves to the previous window
        catalog.refreshThumbnails(for: list.map(\.windowID))

        // A quick Cmd+Tab switches without flashing the panel.
        let work = DispatchWorkItem { [weak self] in self?.showPanel() }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func showPanel() {
        guard isActive else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let screen else { return }
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
    }

    /// Switch to the selected window.
    func commit() {
        guard isActive else { return }
        let index = model.selection
        let chosen = model.windows.indices.contains(index) ? model.windows[index] : nil
        end()
        if let chosen { WindowCatalog.shared.focus(chosen) }
    }

    func select(_ index: Int) {
        model.selection = index
        commit()
    }

    func cancel() { end() }

    private func end() {
        isActive = false
        TapState.shared.switcherActive = false
        safetyTimer?.invalidate()
        safetyTimer = nil
        showWork?.cancel()
        panel.orderOut(nil)
    }
}

struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    @ObservedObject private var catalog = WindowCatalog.shared

    private let cardWidth: CGFloat = 220
    private let cardHeight: CGFloat = 150

    var body: some View {
        GeometryReader { geo in
            let maxColumns = max(1, Int((geo.size.width * 0.85) / (cardWidth + 14)))
            let columns = min(maxColumns, max(model.windows.count, 1))

            ZStack {
                Color.black.opacity(0.001) // catches clicks outside the panel
                    .onTapGesture { WindowSwitcher.shared.cancel() }

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(cardWidth), spacing: 14), count: columns),
                          spacing: 14) {
                    ForEach(Array(model.windows.enumerated()), id: \.element.id) { index, window in
                        card(window, selected: index == model.selection)
                            .onTapGesture { WindowSwitcher.shared.select(index) }
                    }
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 22).fill(.ultraThinMaterial))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.white.opacity(0.12)))
                .frame(maxWidth: geo.size.width * 0.9, maxHeight: geo.size.height * 0.85)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func card(_ window: WindowInfo, selected: Bool) -> some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.35))
                if let thumbnail = catalog.thumbnails[window.windowID] {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .padding(4)
                } else if let icon = window.icon {
                    Image(nsImage: icon).resizable().frame(width: 64, height: 64).opacity(0.9)
                }
            }
            .frame(width: cardWidth - 12, height: cardHeight - 34)

            HStack(spacing: 6) {
                if let icon = window.icon { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                Text(window.displayTitle).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    .foregroundColor(.white)
            }
            .frame(width: cardWidth - 16)
        }
        .padding(6)
        .frame(width: cardWidth, height: cardHeight)
        .background(RoundedRectangle(cornerRadius: 14).fill(selected ? Color.white.opacity(0.22) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? Color.white.opacity(0.6) : .clear, lineWidth: 2))
        .contentShape(Rectangle())
    }
}
