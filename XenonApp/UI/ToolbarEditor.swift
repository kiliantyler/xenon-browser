import SwiftUI
import XenonCore

extension ToolbarButton {
    /// Shared by the live highlight and the editor. The walkthrough passes its own scratch order.
    func keptInMore(_ order: Binding<String>) -> Binding<Bool> {
        Binding {
            Self.named(order.wrappedValue).contains(self)
        } set: { keep in
            let items = Self.named(order.wrappedValue)
            guard items.contains(self) != keep else { return }
            order.wrappedValue = keep ? Self.store(items + [self]) : Self.remove([self], from: items)
        }
    }
}

/// The page and the walkthrough supply different storage. Neither needs a second set of editing rules.
struct ToolbarEditor<Resting: View>: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserTheme) private var theme
    @Environment(\.browserAnimation) private var motion
    @Binding var stored: String
    @Binding var overflow: String
    @State private var editingMore = false
    let pane: CGSize
    let placement: BrowserLayout.Controls
    var layout: ToolbarButton.Layout?
    let editing: Bool
    let drag: CGSize
    var settings: (() -> Void)?
    let done: () -> Void
    @ViewBuilder let resting: () -> Resting

    @Namespace private var space
    @GestureState private var moving: (button: ToolbarButton, point: CGPoint)?
    @State private var pickup: (button: ToolbarButton, point: CGPoint)?
    private var lift: (button: ToolbarButton, point: CGPoint)? { moving ?? pickup }
    @State private var scroll: CGFloat = 0
    private let side = BrowserLayout.editingSlot
    private var saved: [ToolbarButton] { ToolbarButton.stored(stored) }
    private var buttons: [ToolbarButton] { layout?.shown.filter { $0 != .feedback } ?? saved }
    private var showsMore: Bool { layout?.hasMenu ?? !overflow.isEmpty }
    private var slotCount: Int { buttons.count + (showsMore ? 1 : 0) }

    private func canPlace(_ item: ToolbarButton) -> Bool {
        saved.contains(item) || ToolbarButton.canAdd(item, to: saved)
    }

    private var frames: (pill: CGRect, tray: CGRect) {
        BrowserLayout.toolbarEditor(pane: pane, placement: placement, slots: slotCount)
    }

    var body: some View {
        let pill = editing ? frames.pill : placement.buttons
        ZStack {
            if editing {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture(perform: done)
                    .accessibilityHidden(true)
                let tray = frames.tray
                palette
                    .frame(width: tray.width, height: tray.height)
                    .background(theme.paper.opacity(0.85), in: .rect(cornerRadius: 28))
                    .clipShape(.rect(cornerRadius: 28))
                    .floatingBrowserControl(in: RoundedRectangle(cornerRadius: 28))
                    .geometryGroup()
                    .transition(.scale(scale: 0.84, anchor: placement.onRight ? .trailing : .leading)
                        .combined(with: .opacity))
                    .position(x: tray.midX, y: tray.midY)
            }
            // Keep the same glass and clip throughout the hold, expansion and return.
            ZStack {
                if editing { rail } else { resting() }
            }
            .frame(width: pill.width, height: pill.height)
            .clipShape(Capsule())
            .floatingBrowserControl()
            .geometryGroup()
            .offset(editing ? .zero : drag)
            .position(x: pill.midX, y: pill.midY)
            if editing, let lift {
                let raised = !buttons.contains(lift.button) && !pill.contains(lift.point)
                glyph(lift.button)
                    .background(theme.panel, in: Circle())
                    .overlay { Circle().strokeBorder(theme.tint.opacity(0.45)) }
                    .shadow(color: theme.ink.opacity(0.28), radius: 8, y: 6)
                    .scaleEffect(raised && motion != nil ? 1.16 : 1)
                    .offset(y: raised ? -36 : 0)
                    .animation(motion?.speed(2), value: raised)
                    .position(lift.point)
                    .transition(motion == nil ? .identity : .scale(scale: 0.8).combined(with: .opacity))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: pane.width, height: pane.height)
        .coordinateSpace(name: space)
        .accessibilityAddTraits(editing ? .isModal : [])
        .onChange(of: editing) { pickup = nil; scroll = 0; editingMore = false }
        .animation(motion, value: editingMore)
        .animation(motion, value: editing)
        .animation(editing ? motion : nil, value: stored)
    }

    private var palette: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if let settings {
                    BrowserControl(title: "Toolbar Settings", symbol: "gearshape",
                                   feedback: .actionOwned, action: settings)
                }
                Spacer(minLength: 0)
                Picker("Customize Toolbar", selection: $editingMore) {
                    Text("Toolbar").tag(false)
                    Text("More").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 210, minHeight: 44)
                .disabled(lift != nil)
                Spacer(minLength: 0)
                BrowserControl(title: "Done", symbol: "checkmark", feedback: .actionOwned, action: done)
                    .foregroundStyle(theme.paper)
                    .background { Circle().fill(theme.tint).padding(5) }
            }
            .foregroundStyle(theme.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            ScrollView {
                VStack(spacing: 0) {
                    if editingMore {
                        Text("Tap a button to keep it in More, or drag one here from the toolbar.")
                            .font(.footnote)
                            .foregroundStyle(theme.ink.opacity(0.8))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 6)
                    }
                    trayGrid
                }
            }
            .id(editingMore)
        }
    }

    private var trayGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 6, alignment: .top)], spacing: 12) {
            ForEach(ToolbarButton.overflow(ToolbarButton.allCases, excluding: buttons)) { item in
                if editingMore {
                    let kept = item.keptInMore($overflow)
                    Button {
                        if saved.contains(item) {
                            moveToMore(item)
                        } else {
                            kept.wrappedValue.toggle()
                            browser.haptics.play(.tap)
                        }
                    } label: {
                        tile(item, selected: kept.wrappedValue)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityIdentifier("toolbar.more." + item.rawValue)
                    .accessibilityAddTraits(kept.wrappedValue ? .isSelected : [])
                    .help(kept.wrappedValue ? "Remove from More" : "Keep in More")
                } else {
                    let enabled = canPlace(item)
                    let track = { (point: CGPoint?, ended: Bool) in
                        trackPickup(item, at: point, ended: ended)
                    }
                    tile(item, selected: false)
                        // Preserve the source frame while only the lifted copy is visible.
                        .opacity(pickup?.button == item ? 0 : enabled ? 1 : 0.4)
                        .gesture(TabPan(space: space, enabled: enabled, track: track))
                        .gesture(TilePickup(space: space, enabled: enabled, track: track))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(item.title)
                        .accessibilityIdentifier("toolbar.tray." + item.rawValue)
                        .accessibilityAction(named: "Add to Toolbar") { drop(item, at: buttons.count) }
                        .disabled(!enabled)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 18)
    }

    private func tile(_ item: ToolbarButton, selected: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: item.symbol)
                .font(.title2.weight(.medium))
                .foregroundStyle(selected ? theme.paper : theme.tint)
                .frame(width: 52, height: 52)
                .background(selected ? theme.tint : theme.panel, in: .rect(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(theme.tint.opacity(0.12)) }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(theme.paper, theme.tint)
                            .background(theme.paper, in: Circle())
                            .offset(x: 4, y: -4)
                    }
                }
            Text(item.title).font(.caption.weight(.medium)).multilineTextAlignment(.center)
                .foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .animation(motion, value: selected)
    }

    /// A direct sideways drag and a stationary pickup share the same lift and drop.
    /// Only the lift animates. Subsequent locations follow the finger immediately.
    private func trackPickup(_ item: ToolbarButton, at point: CGPoint?, ended: Bool) {
        if ended {
            guard pickup?.button == item else { return }
            pickup = nil
            if let point { finishDrag(item, at: point) }
        } else if let point, canPlace(item) {
            if pickup == nil {
                browser.haptics.play(.pickup)
                withAnimation(motion?.speed(2)) { pickup = (item, point) }
            } else if pickup?.button == item {
                pickup = (item, point)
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
                if showsMore {
                    BrowserControl(title: "Edit More", symbol: "ellipsis.circle") { editingMore = true }
                        .frame(width: side, height: side)
                        .foregroundStyle(theme.tint)
                        .accessibilityIdentifier("toolbar.slot.more")
                }
            }
            .animation(motion, value: target)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in scroll = y }
    }

    private func slot(_ item: ToolbarButton, index: Int) -> some View {
        // Allow a swipe to reveal clipped slots. A hold lifts one for editing instead.
        let overflows = CGFloat(slotCount) * side > pane.height
        return TimelineView(.animation(minimumInterval: 1 / 30, paused: motion == nil)) { time in
            let angle = sin(time.date.timeIntervalSinceReferenceDate * 26 + Double(index) * .pi)
            glyph(item)
                .rotationEffect(.degrees(motion == nil ? 0 : angle * 2))
                .overlay {
                    if motion == nil { Circle().strokeBorder(theme.tint).padding(5) }
                }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(moveGesture(item), isEnabled: !overflows)
        .gesture(TilePickup(space: space, enabled: overflows) { point, ended in
            trackPickup(item, at: point, ended: ended)
        })
        .gesture(TapGesture().onEnded { done() }, isEnabled: item == .handle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("toolbar.slot." + item.rawValue)
        .accessibilityActions {
            if item == .handle { Button("Done", action: done) }
            if index > 0 { Button("Move Up") { drop(item, at: index - 1) } }
            if index + 1 < buttons.count { Button("Move Down") { drop(item, at: index + 1) } }
            if item != .handle {
                Button("Keep in More") { moveToMore(item) }
                Button("Remove") { remove(item) }
            }
        }
    }

    private func moveGesture(_ item: ToolbarButton) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named(space))
            .updating($moving) { value, state, _ in state = (item, value.location) }
            .onEnded { finishDrag(item, at: $0.location) }
    }

    private func finishDrag(_ item: ToolbarButton, at point: CGPoint) {
        if let target = index(for: item, at: point) {
            drop(item, at: target)
        } else if buttons.contains(item), frames.tray.contains(point) {
            if editingMore { moveToMore(item) } else { remove(item) }
        }
    }

    private func moveToMore(_ item: ToolbarButton) {
        guard item != .handle else { return }
        item.keptInMore($overflow).wrappedValue = true
        remove(item)
    }

    private func index(for item: ToolbarButton, at point: CGPoint) -> Int? {
        let pill = frames.pill
        guard pill.contains(point) else { return nil }
        let row = (point.y - pill.minY + scroll) / side
        let inserting = !buttons.contains(item)
        let target = Int(row + (inserting ? 0.25 : 0))
        return min(max(0, target), buttons.count - (inserting ? 0 : 1))
    }

    private func drop(_ item: ToolbarButton, at index: Int) {
        guard buttons.firstIndex(of: item) != index else { return }
        // Translate the visible drop position back into the full preference. A weighted
        // Back/Forward pair may have been skipped even before the last visible item.
        let others = saved.filter { $0 != item }
        let positions = others.indices.filter { buttons.contains(others[$0]) }
        let destination = index < positions.count ? positions[index] : positions.last.map { $0 + 1 } ?? 0
        commit(saved.contains(item) ? ToolbarButton.move([item], to: destination, in: saved)
                                    : ToolbarButton.insert(item, at: destination, into: saved))
    }

    private func remove(_ item: ToolbarButton) {
        commit(ToolbarButton.remove(item, from: saved))
    }

    private func commit(_ order: String) {
        guard order != ToolbarButton.store(saved) else { return }
        stored = order
        browser.haptics.play(.tap)
    }
}

/// Unlike TabPan, a stationary pickup begins before the first point of movement.
/// A scroll that starts first cancels this recognizer without lifting anything.
private struct TilePickup: UIGestureRecognizerRepresentable {
    let space: Namespace.ID
    let enabled: Bool
    let track: (CGPoint?, Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.22
        hold.allowableMovement = 10
        return hold
    }

    func updateUIGestureRecognizer(_ hold: UILongPressGestureRecognizer, context: Context) {
        hold.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ hold: UILongPressGestureRecognizer, context: Context) {
        switch hold.state {
        case .began, .changed, .ended:
            track(context.converter.location(in: .named(space)), hold.state == .ended)
        case .cancelled: track(nil, true)
        default: break
        }
    }
}

/// A press starts on touch-down. Crossing the pill's drag threshold disarms it
/// until lift-off, even if the finger returns to the starting point.
private struct ToolbarHold: ViewModifier {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    @GestureState private var pressing = false
    @State private var preparing = false
    let open: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay {
                Circle()
                    .fill(.tint.opacity(0.18))
                    .overlay { Circle().strokeBorder(.tint, lineWidth: 2) }
                    .frame(width: 40, height: 40)
                    .opacity(preparing ? 1 : 0)
                    .scaleEffect(preparing || motion == nil ? 1 : 0.65)
                    .animation(motion?.speed(2), value: preparing)
                    .allowsHitTesting(false)
            }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5, maximumDistance: 10)
                .updating($pressing) { value, state, _ in state = value }
                .onEnded { _ in open() })
            .task(id: pressing) {
                preparing = false
                guard pressing else { return }
                do {
                    try await Task.sleep(for: .milliseconds(280))
                    preparing = true
                    browser.haptics.play(.pull(.first))
                } catch { return }
            }
            .accessibilityAction(named: "Customize Toolbar", open)
    }
}

extension View {
    func toolbarHold(_ open: @escaping () -> Void) -> some View {
        modifier(ToolbarHold(open: open))
    }
}
