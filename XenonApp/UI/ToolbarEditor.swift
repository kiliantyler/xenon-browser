import SwiftUI
import XenonCore

/// The page and the walkthrough supply different storage. Neither needs a second set of editing rules.
struct ToolbarEditor: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserTheme) private var theme
    @Environment(\.browserAnimation) private var motion
    @Binding var stored: String
    let pane: CGSize
    let placement: BrowserLayout.Controls
    var settings: (() -> Void)?
    let done: () -> Void

    @Namespace private var space
    @GestureState private var lift: (button: ToolbarButton, point: CGPoint)?
    @State private var scroll: CGFloat = 0
    private let side = BrowserLayout.editingSlot
    private var buttons: [ToolbarButton] { ToolbarButton.stored(stored) }
    private var frames: (pill: CGRect, tray: CGRect) {
        BrowserLayout.toolbarEditor(pane: pane, placement: placement, slots: buttons.count)
    }

    var body: some View {
        let (pill, tray) = frames
        ZStack {
            Color.black.opacity(0.36)
                .onTapGesture(perform: done)
                .accessibilityHidden(true)
            palette
                .frame(width: tray.width, height: tray.height)
                .background(theme.paper, in: RoundedRectangle(cornerRadius: 26))
                .clipShape(RoundedRectangle(cornerRadius: 26))
                .geometryGroup()
                .position(x: tray.midX, y: tray.midY)
                .transition(.opacity.combined(with: .offset(x: placement.onRight ? 24 : -24)))
            rail
                .frame(width: pill.width, height: pill.height)
                .clipShape(Capsule())
                .floatingBrowserControl()
                .geometryGroup()
                .position(x: pill.midX, y: pill.midY)
                .transition(.scale(scale: 44 / side).combined(with: .opacity))
            if let lift {
                glyph(lift.button)
                    .background(theme.panel, in: Circle())
                    .shadow(radius: 5, y: 2)
                    .position(lift.point)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transaction { $0.animation = nil }
            }
        }
        .frame(width: pane.width, height: pane.height)
        .coordinateSpace(name: space)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, done)
        .animation(motion, value: buttons)
    }

    private var palette: some View {
        VStack(spacing: 0) {
            HStack {
                if let settings {
                    BrowserControl(title: "Toolbar Settings", symbol: SettingsPage.toolbars.symbol,
                                   feedback: .actionOwned, action: settings)
                }
                Spacer()
                BrowserControl(title: "Done", symbol: "checkmark", feedback: .actionOwned, action: done)
            }
            .foregroundStyle(theme.tint)
            .padding(.horizontal, 8)
            Divider()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], spacing: 12) {
                    ForEach(ToolbarButton.allCases.filter { $0 != .feedback && !buttons.contains($0) }) { item in
                        let enabled = ToolbarButton.canAdd(item, to: buttons)
                        VStack(spacing: 4) {
                            glyph(item).background(theme.mist, in: RoundedRectangle(cornerRadius: 16))
                            Text(item.title).font(.caption).multilineTextAlignment(.center)
                                .foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .opacity(enabled && lift?.button != item ? 1 : 0.4)
                        .simultaneousGesture(drag(item, fromTray: true), isEnabled: enabled)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(item.title)
                        .accessibilityIdentifier("toolbar.tray." + item.rawValue)
                        .accessibilityAction(named: "Add to Toolbar") { drop(item, at: buttons.count) }
                        .disabled(!enabled)
                    }
                }
                .padding(12)
            }
        }
    }

    private func glyph(_ item: ToolbarButton) -> some View {
        ToolbarButton.preview([item], bar: false, scale: 1)
            .frame(width: side, height: side)
            .foregroundStyle(theme.tint)
    }

    private var rail: some View {
        let target = lift.flatMap { index(for: $0.button, at: $0.point) }
        let source = buttons.firstIndex { $0 == lift?.button }
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(buttons.enumerated()), id: \.element) { index, item in
                    // Keep the source mounted until the gesture ends, including a cancelled drag.
                    let compacted = index - (index > (source ?? index) ? 1 : 0)
                    let position = compacted + (compacted >= (target ?? buttons.count) ? 1 : 0)
                    slot(item, index: index)
                        .opacity(source == index ? 0 : 1)
                        .offset(y: target == nil ? 0 : CGFloat(position - index) * side)
                }
            }
            .animation(motion, value: target)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in scroll = y }
    }

    private func slot(_ item: ToolbarButton, index: Int) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: motion == nil)) { time in
            let angle = sin(time.date.timeIntervalSinceReferenceDate * 26 + Double(index) * .pi)
            glyph(item)
                .rotationEffect(.degrees(motion == nil ? 0 : angle * 2))
                .overlay {
                    if motion == nil { Circle().strokeBorder(theme.tint).padding(5) }
                }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(drag(item, fromTray: false))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("toolbar.slot." + item.rawValue)
        .accessibilityActions {
            if index > 0 { Button("Move Up") { drop(item, at: index - 1) } }
            if index + 1 < buttons.count { Button("Move Down") { drop(item, at: index + 1) } }
            if item != .handle { Button("Remove") { remove(item) } }
        }
    }

    private func drag(_ item: ToolbarButton, fromTray: Bool) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named(space))
            .updating($lift) { value, state, _ in
                if fromTray && state == nil && abs(value.translation.width) < abs(value.translation.height) { return }
                state = (item, value.location)
            }
            .onEnded { value in
                if let target = index(for: item, at: value.location) {
                    drop(item, at: target)
                } else if !fromTray && frames.tray.contains(value.location) {
                    remove(item)
                }
            }
    }

    private func index(for item: ToolbarButton, at point: CGPoint) -> Int? {
        let pill = frames.pill
        guard pill.contains(point) else { return nil }
        let row = (point.y - pill.minY + scroll) / side
        let adding = !buttons.contains(item)
        let target = Int(row + (adding ? 0.25 : 0))
        return min(max(0, target), buttons.count - (adding ? 0 : 1))
    }

    private func drop(_ item: ToolbarButton, at index: Int) {
        commit(buttons.contains(item) ? ToolbarButton.move([item], to: index, in: buttons)
                                     : ToolbarButton.insert(item, at: index, into: buttons))
    }

    private func remove(_ item: ToolbarButton) {
        commit(ToolbarButton.remove(item, from: buttons))
    }

    private func commit(_ order: String) {
        guard order != ToolbarButton.store(buttons) else { return }
        stored = order
        browser.haptics.play(.tap)
    }
}
