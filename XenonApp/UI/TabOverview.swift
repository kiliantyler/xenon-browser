import SwiftUI
import XenonCore

/// Every open tab as a card, big enough to tell apart. The private tabs and each tab group are pages side by
/// side, and the page a tab shows shrinks into its card and grows back out of it.
struct TabOverview: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    @Environment(\.dynamicTypeSize) private var typeSize
    let supportsSplit: Bool
    /// The free run of the status band, where a page's title goes.
    let band: CGRect?
    /// The edge a start page keeps clear for the address, and how much of it.
    let addressEdge: VerticalEdge
    let addressRoom: CGFloat
    /// Whether the overview has taken the screen from the page under it; that page's controls fade with it.
    @Binding var covers: Bool
    let openSettings: () -> Void
    let close: () -> Void
    @State var page: TabSet?
    /// The tab whose page is shrinking into its card or growing out of it.
    @State var flying: BrowserTab?
    /// How much of the screen the flying page fills: all of it at 1, its card at 0.
    @State private var zoom: CGFloat = 1
    @State private var card = CGRect.zero
    @State private var arriving = true
    @State private var cards = CardFrames()
    @State private var tools = TabTools()
    @AppStorage(ToolbarOptions.tabLayoutKey) private var layout = ToolbarOptions.tabLayouts[0]
    private var stacked: Bool { layout != ToolbarOptions.tabLayouts[1] }

    private var current: TabSet { page ?? TabSet(isPrivate: false, group: browser.currentGroup) }

    private func switchGroup(_ id: UUID?) { show(TabSet(isPrivate: false, group: id)) }

    nonisolated fileprivate static let space = "browser.tabOverview"

    private var pages: [TabSet] {
        [TabSet(isPrivate: true, group: nil), TabSet(isPrivate: false, group: nil)]
            + browser.groups.map { TabSet(isPrivate: false, group: $0.id) }
    }

    private var showsPrivate: Bool { page?.isPrivate == true }

    /// The tabs on a page, and none of the private page while it is locked.
    private func tabs(on set: TabSet?) -> [BrowserTab] {
        guard let set else { return [] }
        let listed = browser.listedTabs(in: set, matching: set == page ? tools.query : "")
        guard let openingFrom = cards.openingFrom else { return listed }
        return listed.filter { openingFrom.contains($0.id) }
    }

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            // The whole display, in the coordinates the cards report theirs in.
            let screen = CGRect(x: -insets.leading, y: -insets.top,
                                width: proxy.size.width + insets.leading + insets.trailing,
                                height: proxy.size.height + insets.top + insets.bottom)
            let shape = PageShape(screen: screen, insets: insets, addressEdge: addressEdge, addressRoom: addressRoom)
            ScrollViewReader { pager in
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(pages, id: \.self) { panel($0, shape).frame(width: proxy.size.width) }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $page)
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("browser.previewGrid")
                // A scroll view starts at its first page whatever its position names, and a display that
                // folds leaves it between two.
                .onAppear { settle(pager) }
                .onChange(of: proxy.size) { settle(pager) }
            }
            .overlay(alignment: .bottom) { bar(shape) }
            .allowsHitTesting(cards.openingFrom == nil)
            .opacity(1 - zoom)
            .blur(radius: 12 * zoom)
            .overlay(alignment: .topLeading) {
                ZStack {
                    // Private Browsing can lock while the overview is up, as the app comes back from the background.
                    if let flying, !browser.isLocked(flying) {
                        TabPreview(tab: flying, shape: shape)
                            .transition(.identity)
                    }
                }
                .flown(to: card, from: screen, zoom: zoom)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            // Pinching the overview open goes back to the page.
            .simultaneousGesture(MagnifyGesture().onEnded {
                if $0.magnification > 1.25, let tab = browser.selectedTab { leave(for: tab, shape) }
            })
        }
        .coordinateSpace(.named(Self.space))
        .background(XenonTheme.window.ignoresSafeArea())
        // VoiceOver keeps to the overview while it stands over the browser.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .modifier(TabDialogs(tools: $tools, page: current, tabs: tabs(on: page), finish: close, show: switchGroup))
        .task {
            // ponytail: a flying page whose card is too far down the grid to exist yet fades in after a beat.
            if flying != nil { try? await Task.sleep(for: .milliseconds(250)) }
            arrive(at: nil)
        }
    }

    /// Put the pager squarely on its page.
    private func settle(_ pager: ScrollViewProxy) {
        guard let page else { return }
        var jump = Transaction()
        jump.disablesAnimations = true
        withTransaction(jump) { pager.scrollTo(page, anchor: .leading) }
    }

    private func show(_ set: TabSet) {
        withAnimation(motion) { page = set }
    }

    /// The flying page shrinks into its card at `frame`; with no card to shrink into, the overview fades in.
    private func arrive(at frame: CGRect?) {
        guard arriving else { return }
        arriving = false
        if let frame { card = frame } else { flying = nil }
        withAnimation(motion) {
            zoom = 0
            covers = true
        } completion: { if zoom == 0 { flying = nil } }
    }

    /// Leave for `tab`: its card grows into the page where that card is on screen, and the overview fades
    /// where it is not.
    private func leave(for tab: BrowserTab?, _ shape: PageShape, from source: CGRect? = nil) {
        arriving = false
        guard motion != nil, browser.splitTab == nil, let tab, !browser.isLocked(tab), tab.lastError == nil,
              tab.url == nil || tab.cachedPreview != nil,
              let frame = source ?? cards.frames[tab.id], frame.intersects(shape.screen) else { return close() }
        flying = tab
        card = frame
        withAnimation(motion) {
            zoom = 1
            covers = false
        } completion: { close() }
    }

    private func openTab(in set: TabSet, _ shape: PageShape) {
        guard cards.openingFrom == nil else { return }
        // WebKit preparation can run a layout pass inside newTab. Freeze membership before insertion.
        cards.openingFrom = Set(browser.tabs.map(\.id))
        let tab = browser.newTab(in: set)
        leave(for: tab, shape, from: cards.newButton)
    }

    private func panel(_ set: TabSet, _ shape: PageShape) -> some View {
        let tabs = tabs(on: set)
        let title = !tools.query.isEmpty && set == page ? nil : set.isPrivate ? "Private" : browser.groups.first { $0.id == set.group }?.name
        // A long group name wraps at large text sizes instead of running off the screen.
        let heading = title.map {
            Text($0).font(.largeTitle.bold()).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .accessibilityAddTraits(.isHeader)
        }
        return Group {
            if set.isPrivate && browser.privateIsLocked {
                // Remove the whole stack immediately, without animating private cards out behind the lock.
                Color.clear
            } else if stacked {
                VStack(alignment: .leading, spacing: 8) {
                    if band == nil { heading.padding(.horizontal, 34) }
                    let canClose = set == page && tools.selection == nil && !tools.sorting
                        && tools.search == nil && !tools.closable(tabs).isEmpty
                    TabStack(tabs: tabs, shape: shape, selected: browser.selectedTabID,
                             closeAll: canClose ? { tools.pulledToClose = true } : nil) { tab, focused in
                        card(tab, shape, focused: focused)
                    }
                }
                .padding(.top, 16)
                .padding(.bottom, 130)
                .clipped()
            } else {
                tiles(tabs, shape, heading: heading)
            }
        }
        .animation(motion, value: stacked)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            ZStack {
                if set.isPrivate, browser.privateIsLocked {
                    PrivateLock()
                } else if tabs.isEmpty && set == page && !tools.query.isEmpty {
                    ContentUnavailableView.search(text: tools.query)
                } else if tabs.isEmpty {
                    // A page with no tabs says so; the private one says what it is for.
                    ContentUnavailableView {
                        Label(set.isPrivate ? "Private Browsing" : "No Tabs",
                              systemImage: set.isPrivate ? "hand.raised.fill" : "square.on.square")
                    } description: {
                        if set.isPrivate {
                            Text("Private tabs stay out of your history, and their cookies go when you close them.")
                        }
                    } actions: {
                        if !set.isPrivate {
                            if !browser.undoTabs.isEmpty {
                                UndoCloseButton(finish: close)
                            } else if let last = browser.recentlyClosed.first {
                                BrowserControl(title: "Reopen last closed tab", symbol: "arrow.uturn.backward") {
                                    browser.reopen(last)
                                    close()
                                }
                                .floatingBrowserControl()
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(motion, value: tabs.isEmpty)
        }
        .overlay(alignment: .topLeading) {
            if let band {
                heading.frame(width: band.width - 40, height: band.height, alignment: .leading)
                    .offset(x: band.minX + 20, y: band.minY)
            }
        }
        // Each page is a panel of its own while one is swiped to the next.
        .background {
            ZStack {
                Color(uiColor: .systemGray4)
                    .scrollTransition(.animated(.easeOut(duration: 0.15))) { edge, phase in
                        edge.opacity(phase.isIdentity ? 0 : 1)
                    }
                RoundedRectangle(cornerRadius: 44).fill(XenonTheme.window).padding(.horizontal, 5)
            }
            .ignoresSafeArea()
        }
    }

    private func tiles(_ tabs: [BrowserTab], _ shape: PageShape, heading: (some View)?) -> some View {
        // One tab gets a single large card; more share a grid of two columns on a phone and three on a
        // wider display.
        let large = typeSize.isAccessibilitySize
        // Large text makes cards wider, so their titles have room to wrap.
        let least = max(150, shape.screen.width / 3.6) * (large ? 1.5 : 1)
        let columns: [GridItem]
        if tabs.count == 1 {
            columns = [GridItem(.fixed(shape.screen.width * 0.54))]
        } else if tabs.count > 2 && shape.screen.width < 500 {
            // Leave both captions above the controls on a portrait phone.
            let available = shape.screen.height - shape.insets.top - shape.insets.bottom - 230
            let width = max(108, available / 2 * shape.screen.width / shape.screen.height)
            columns = Array(repeating: GridItem(.fixed(width * (large ? 2 : 1)), spacing: 24),
                            count: BrowserLayout.cardColumns(2, accessibilityText: large))
        } else {
            columns = [GridItem(.adaptive(minimum: least, maximum: least * 1.5), spacing: 18)]
        }
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if band == nil { heading }
                    LazyVGrid(columns: columns, spacing: 22) {
                        ForEach(tabs) { card($0, shape) }
                    }
                    .animation(motion, value: tabs.map(\.id))
                }
                .padding(.horizontal, 34)
                .padding(.top, 16)
                .padding(.bottom, 150)
            }
            .onAppear { if let id = browser.selectedTabID { reader.scrollTo(id, anchor: .center) } }
        }
    }

    private func card(_ tab: BrowserTab, _ shape: PageShape, focused: Bool = true) -> some View {
        TabCard(tab: tab, shape: shape, stacked: stacked, focused: focused, supportsSplit: supportsSplit,
                sorting: tools.sorting, marked: tools.selection?.contains(tab.id),
                flying: flying?.id == tab.id, finish: { leave(for: nil, shape) }) { frame in
            cards.frames[tab.id] = frame
            guard flying?.id == tab.id, frame.intersects(shape.screen) else { return }
            // The grid scrolls to the card after it first says where it is, so a page shrinking into it follows.
            if arriving { arrive(at: frame) } else if zoom == 0 { card = frame }
        } select: {
            if tools.shouldOpen(tab.id) {
                browser.select(tab)
                leave(for: tab, shape)
            }
        }
    }

    private func bar(_ shape: PageShape) -> some View {
        // Beside Private stands the group that is up, or the one to go back to.
        let regular = page.flatMap { $0.isPrivate ? nil : $0 } ?? TabSet(isPrivate: false, group: browser.currentGroup)
        let members = browser.tabs(inGroup: regular.group)
        let count = cards.openingFrom.map { ids in members.count { ids.contains($0.id) } } ?? members.count
        let group = browser.groups.first { $0.id == regular.group }?.name
        let empty = tabs(on: page).isEmpty
        return ZStack(alignment: .bottom) {
            if !showsPrivate && !empty {
                UndoCloseButton(finish: close).padding(.bottom, 62)
            }
            TabOptions(tools: $tools, page: current, tabs: tabs(on: page), show: switchGroup,
                       openSettings: openSettings, layout: $layout)
                .labelStyle(.iconOnly)
                .buttonStyle(BrowserIconButtonStyle(size: CGSize(width: 52, height: 52)))
                .foregroundStyle(.tint)
                .floatingBrowserControl()
                .help("Tab options")
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Tabs", selection: Binding { showsPrivate } set: { show($0 ? pages[0] : regular) }) {
                Text("Private").tag(true)
                Text(group ?? (count == 1 ? "1 Tab" : "\(count) Tabs")).tag(false)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .frame(width: 190)
            .padding(.bottom, 6)
            VStack(spacing: 12) {
                BrowserControl(title: showsPrivate ? "New private tab" : "New tab", symbol: "plus") {
                    openTab(in: page ?? regular, shape)
                }
                // With no tab in front there is no page menu to carry the keyboard's New Tab and New Private Tab.
                .keyboardShortcut(browser.selectedTab == nil ? KeyboardShortcut("t") : nil)
                .background {
                    if browser.selectedTab == nil {
                        Button("New Private Tab") {
                            openTab(in: pages[0], shape)
                        }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                        .opacity(0)
                        .accessibilityHidden(true)
                    }
                }
                .frame(width: 52, height: 52)
                .floatingBrowserControl()
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Self.space)) }) {
                    cards.newButton = $0
                }
                // A page with no tabs has nothing to go back to.
                if !empty {
                    let closeAll = tools.closeTitle(tabs(on: page), current)
                    let closable = tools.closable(tabs(on: page))
                    let menuAction = closable.isEmpty ? nil : UIAction(
                        title: closeAll, image: UIImage(systemName: "xmark"), attributes: .destructive
                    ) { _ in tools.asksToCloseAll = true }
                    BrowserControl(title: "Close tab overview", symbol: "checkmark", menuAction: menuAction) {
                        // With no tab in front, the first on this page comes forward.
                        if browser.selectedTab == nil, let first = tabs(on: page).first { browser.select(first) }
                        leave(for: browser.selectedTab, shape)
                    }
                    .frame(width: 52, height: 52)
                    .foregroundStyle(.white)
                    .background(.tint, in: Circle())
                    .accessibilityActions {
                        if !closable.isEmpty { Button(closeAll) { tools.asksToCloseAll = true } }
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(motion, value: empty)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 25)
        .padding(.bottom, 8)
    }
}

/// Each group owns its scroll position. Browsing previews never activates a web view.
private struct TabStack<Card: View>: View {
    @Environment(\.browserAnimation) private var motion
    @Environment(\.layoutDirection) private var direction
    @ScaledMetric(relativeTo: .subheadline) private var caption: CGFloat = 44
    let tabs: [BrowserTab]
    let shape: PageShape
    let selected: UUID?
    let closeAll: (() -> Void)?
    let card: (BrowserTab, Bool) -> Card
    @State private var centered: (id: UUID, index: Int)?
    @State private var drag: CGFloat = 0
    @State private var stretchImpact = 0.0

    private var snap: Animation? { motion == nil ? nil : .snappy(duration: 0.18, extraBounce: 0) }

    /// Resolve the neighbour in the first layout after removal. Waiting for onChange would
    /// animate from the first tab and then jump back to the slot that was just vacated.
    private func focus(in ids: [UUID]) -> (id: UUID, index: Int)? {
        guard !ids.isEmpty else { return nil }
        let target = centered?.id ?? selected
        let index = ids.firstIndex { $0 == target } ?? min(centered?.index ?? 0, ids.count - 1)
        return (ids[index], index)
    }

    var body: some View {
        let ids = tabs.map(\.id)
        GeometryReader { proxy in
            let available = max(80, proxy.size.height - caption)
            let width = max(1, min(proxy.size.width * 0.70, available * shape.screen.width / shape.screen.height))
            let step = width * 0.78
            let sign: CGFloat = direction == .rightToLeft ? -1 : 1
            let index = focus(in: ids)?.index ?? 0
            let state = BrowserLayout.tabStack(from: index, count: ids.count, step: step, drag: drag)
            let front = max(0, min(ids.count - 1, Int(state.position.rounded())))
            // Only materialize the previews near the finger, even in a restored session of hundreds.
            let range = max(0, front - 2)..<min(ids.count, front + 3)
            ZStack {
                ForEach(Array(zip(range, tabs[range])), id: \.1.id) { slot, tab in
                    let distance = CGFloat(slot) - state.position
                    let depth = min(1, max(0, -distance))
                    card(tab, slot == front)
                        .frame(width: width)
                        .scaleEffect(1 - depth * 0.04)
                        .offset(x: sign * max(-width * 0.23, distance * step))
                        .opacity(min(1, max(0, 2 + distance)))
                        // Keep a departing card in front of the one it uncovers until it exits.
                        .zIndex(Double(slot + 1))
                        .accessibilityHidden(slot != front)
                        .transition(motion == nil ? .opacity :
                            .asymmetric(insertion: .identity, removal: .offset(y: -shape.screen.height)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay(alignment: .leading) {
                if closeAll != nil {
                    closeIndicator(pull: state.pull, sign: sign)
                }
            }
            .animation(motion?.speed(1.2), value: ids)
            .allowsHitTesting(!ids.isEmpty)
            .sensoryFeedback(trigger: stretchImpact) { old, new in
                guard new > old else { return nil }
                return new == 1 ? .impact(flexibility: .rigid, intensity: 0.9)
                                : .impact(weight: .light, intensity: new)
            }
            .gesture(TabPan(axis: .horizontal, browsing: true, enabled: !ids.isEmpty) { _, offset, speed, ended in
                guard !ids.isEmpty else { return }
                let travel = sign * offset
                let movement = BrowserLayout.tabStack(from: index, count: ids.count, step: step,
                                                     drag: travel, velocity: sign * speed)
                guard ended else {
                    drag = travel
                    if closeAll != nil && movement.pull > 0 {
                        stretchImpact = BrowserLayout.tabPullImpact(movement.pull, after: stretchImpact)
                    }
                    return
                }
                stretchImpact = 0
                withAnimation(snap) {
                    centered = (ids[movement.target], movement.target)
                    drag = 0
                }
                if movement.pull >= 1 { closeAll?() }
            })
            .accessibilityScrollAction { edge in
                guard edge == .leading || edge == .trailing else { return }
                let next = index + (edge == .leading ? -1 : 1)
                guard ids.indices.contains(next) else { return }
                withAnimation(snap) { centered = (ids[next], next) }
            }
        }
        .onChange(of: ids, initial: true) {
            drag = 0
            stretchImpact = 0
            centered = focus(in: ids)
        }
    }

    private func closeIndicator(pull: CGFloat, sign: CGFloat) -> some View {
        let progress = min(1, pull)
        let armed = pull >= 1
        let radius: CGFloat = 27
        let center = motion == nil ? 56 : progress * 80 - 18
        return ZStack(alignment: .leading) {
            if motion != nil {
                PullEdge(reach: center, radius: radius)
                    .fill(.black)
                    .scaleEffect(x: armed ? 0.01 : 1, anchor: .leading)
                    .opacity(armed ? 0 : 1)
                    .animation(.snappy(duration: 0.15), value: armed)
            }
            Image(systemName: "xmark")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 2 * radius, height: 2 * radius)
                .background(armed ? Color.red : Color.black, in: Circle())
                .scaleEffect(armed ? 1.06 : 1)
                .offset(x: armed && motion != nil ? 10 : 0)
                .animation(motion == nil ? nil : .spring(duration: 0.24, bounce: 0.28), value: armed)
                .offset(x: center - radius)
        }
        .frame(width: 110, height: 260, alignment: .leading)
        // Draw from x = 0, then mirror the disc and its connection together on a right-to-left display.
        .environment(\.layoutDirection, .leftToRight)
        .compositingGroup()
        .shadow(color: .secondary.opacity(0.5), radius: 23)
        .scaleEffect(x: sign)
        .opacity(min(1, progress * 5))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The sides of the pull narrow as the disc moves away. A circle alone cannot show the
/// connection to the edge or the neck recoiling when the disc breaks free.
private struct PullEdge: Shape {
    var reach: CGFloat
    let radius: CGFloat

    var animatableData: CGFloat {
        get { reach }
        set { reach = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let y = rect.midY
        let x = max(0, reach)
        let stretch = min(1, x / (radius * 2.3))
        let neck = radius * (1 - 0.85 * stretch)
        let waist = x * 0.36
        let join = max(waist, x - radius * 0.6)
        let handle = min(8, (join - waist) / 2)
        let tangent = radius * 0.8
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.minY))
        path.addCurve(to: CGPoint(x: waist, y: y - neck),
                      control1: CGPoint(x: 0, y: y - neck * 1.5),
                      control2: CGPoint(x: waist * 0.15, y: y - neck))
        path.addCurve(to: CGPoint(x: join, y: y - tangent),
                      control1: CGPoint(x: waist + (join - waist) * 0.5, y: y - neck),
                      control2: CGPoint(x: join - handle, y: y - tangent + handle * 0.75))
        path.addLine(to: CGPoint(x: x, y: y))
        path.addLine(to: CGPoint(x: join, y: y + tangent))
        path.addCurve(to: CGPoint(x: waist, y: y + neck),
                      control1: CGPoint(x: join - handle, y: y + tangent - handle * 0.75),
                      control2: CGPoint(x: waist + (join - waist) * 0.5, y: y + neck))
        path.addCurve(to: CGPoint(x: 0, y: rect.maxY),
                      control1: CGPoint(x: waist * 0.15, y: y + neck),
                      control2: CGPoint(x: 0, y: y + neck * 1.5))
        path.closeSubpath()
        return path
    }
}

/// The display a tab's page fills, for drawing that page at any other size.
private struct PageShape {
    /// The whole display, in the overview's coordinates.
    let screen: CGRect
    let insets: EdgeInsets
    let addressEdge: VerticalEdge
    let addressRoom: CGFloat
}

/// Where each card's page is, kept out of view state so that a scrolling grid redraws nothing.
private final class CardFrames {
    var frames: [UUID: CGRect] = [:]
    var newButton: CGRect?
    /// The outgoing frame must be frozen synchronously. A SwiftUI state write can land after
    /// the layout pass triggered by WebKit while the new tab is being prepared.
    var openingFrom: Set<UUID>?
}

/// Moves a view the size of `screen` onto `card`, or anywhere on its way to filling the screen.
private struct Flight: GeometryEffect {
    var card: CGRect
    let screen: CGRect
    var zoom: CGFloat

    /// The card as well as the zoom: a card that changes size as tabs come and go takes its page with it.
    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(card.animatableData, zoom) }
        set {
            card.animatableData = newValue.first
            zoom = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let scale = card.width / screen.width * (1 - zoom) + zoom
        let move = CGAffineTransform(translationX: card.midX + (screen.midX - card.midX) * zoom - screen.width * scale / 2,
                                     y: card.midY + (screen.midY - card.midY) * zoom - screen.height * scale / 2)
        return ProjectionTransform(move.scaledBy(x: scale, y: scale))
    }
}

private extension View {
    /// Draws a view the size of `screen` on `card`, with the card's corners, or on its way to filling the screen.
    func flown(to card: CGRect, from screen: CGRect, zoom: CGFloat = 0) -> some View {
        frame(width: screen.width, height: screen.height)
            .clipShape(RoundedRectangle(cornerRadius: card.width > 0 ? 12 * screen.width / card.width * (1 - zoom) : 0))
            .modifier(Flight(card: card, screen: screen, zoom: zoom))
    }
}

/// A picture of a page across the width it is given, from its top down.
struct PagePicture: View {
    let image: UIImage

    var body: some View {
        Color.clear.overlay(alignment: .top) {
            Image(uiImage: image).resizable().scaledToFill().accessibilityIdentifier("browser.pagePreview")
        }
    }
}

/// A tab's page at the size of the display: its last capture, or the start page itself.
private struct TabPreview: View {
    @ObservedObject var tab: BrowserTab
    let shape: PageShape
    var stacked = false

    var body: some View {
        if tab.url == nil {
            NewTabView(tab: tab, controlsEdge: shape.addressEdge, controlsHeight: shape.addressRoom)
                .safeAreaPadding(shape.insets)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else if let image = tab.cachedPreview {
            PagePicture(image: image).background(Color(uiColor: .secondarySystemBackground))
        } else {
            VStack(spacing: 16) {
                if stacked, !tab.isPrivate, let url = tab.url, let site = AddressSuggestions.site(of: url) {
                    // Use only the saved icon. An unavailable preview must never start a site request.
                    IconTile(url: nil, site: site, initial: String(site.prefix(1)).uppercased(), size: 80)
                } else {
                    Image(systemName: "globe").font(.system(size: stacked ? 80 : 96))
                }
                if stacked, !tab.isPrivate, let host = tab.displayHost {
                    Text(host).font(.title2).lineLimit(1).truncationMode(.middle)
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .secondarySystemBackground))
        }
    }
}

/// Search is scoped to the side that opened it. Reordering is explicit so a drag never dismisses a card.
@MainActor
private struct TabTools {
    var selection: Set<UUID>?
    var group = GroupEdit()
    var showsClosed = false
    var asksToCloseAll = false
    var pulledToClose = false

    mutating func shouldOpen(_ id: UUID) -> Bool {
        guard !sorting else { return false }
        guard selection != nil else { return true }
        selection?.formSymmetricDifference([id])
        return false
    }

    func closable(_ tabs: [BrowserTab]) -> Set<UUID> {
        Set(tabs.filter { !$0.isPinned }.map(\.id))
    }

    func closeTitle(_ tabs: [BrowserTab], _ page: TabSet) -> String {
        let count = closable(tabs).count
        let kind = page.isPrivate ? "Private " : ""
        return count == 1 ? "Close \(kind)Tab" : "Close All \(count) \(kind)Tabs"
    }

    var search: String?
    var sorting = false
    var query: String { search?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
}

private struct TabSearch: View {
    @Binding var tools: TabTools
    @FocusState private var focused: Bool

    var body: some View {
        if tools.search != nil {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search tabs", text: Binding { tools.search ?? "" } set: { tools.search = $0 })
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($focused)
                BrowserControl(title: "End tab search", symbol: "xmark") { tools.search = nil }
            }
            .padding(.leading, 16)
            .floatingBrowserControl()
            .frame(maxWidth: 500)
            .padding(.horizontal)
            .onAppear { focused = true }
        }
    }
}

struct GroupEdit {
    var naming = false
    var name = ""
    var renaming: UUID?
    var deleting: TabGroup?

    mutating func edit(_ group: TabGroup? = nil) {
        renaming = group?.id
        name = group?.name ?? ""
        naming = true
    }
}

struct GroupActions: View {
    @EnvironmentObject private var browser: BrowserStore
    let group: TabGroup
    @Binding var edit: GroupEdit

    var body: some View {
        Button("Rename Tab Group", systemImage: "pencil") { edit.edit(group) }
        if browser.groups.first?.id != group.id {
            Button("Move Group Earlier", systemImage: "arrow.up") { browser.moveGroup(group.id, by: -1) }
        }
        if browser.groups.last?.id != group.id {
            Button("Move Group Later", systemImage: "arrow.down") { browser.moveGroup(group.id, by: 1) }
        }
        Button("Delete Tab Group", systemImage: "trash", role: .destructive) { edit.deleting = group }
    }
}

struct GroupDialogs: ViewModifier {
    @EnvironmentObject private var browser: BrowserStore
    @Binding var edit: GroupEdit
    var show: (UUID?) -> Void = { _ in }

    func body(content: Content) -> some View {
        let group = edit.deleting
        let members = group.map { browser.tabs(inGroup: $0.id) } ?? []
        let count = members.count
        let eligible = members.filter { !$0.isPinned }.count
        let title = "Delete “\(group?.name ?? "")” (\(count == 1 ? "1 tab" : "\(count) tabs"))?"
        content
            .alert(edit.renaming == nil ? "New Tab Group" : "Rename Tab Group", isPresented: $edit.naming) {
                TextField("Name", text: $edit.name)
                Button("Cancel", role: .cancel) {}
                Button(edit.renaming == nil ? "Create" : "Rename") {
                    if let id = edit.renaming {
                        browser.renameGroup(id, to: edit.name)
                    } else {
                        browser.newGroup(named: edit.name)
                        show(browser.currentGroup)
                    }
                }
                .disabled(edit.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .confirmationDialog(title, isPresented: Binding { group != nil } set: {
                if !$0 { edit.deleting = nil }
            }, titleVisibility: .visible, presenting: group) { target in
                Button(count == 0 ? "Delete Empty Group" : "Keep Tabs in Main List") {
                    browser.deleteGroup(target.id)
                    show(nil)
                }
                if eligible > 0 {
                    Button(eligible == 1 ? "Close 1 Tab" : "Close \(eligible) Tabs", role: .destructive) {
                        browser.deleteGroup(target.id, closingTabs: true)
                        show(nil)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                if count > eligible { Text("Pinned tabs move to the main tab list.") }
            }
    }
}

private struct MoveTabs: View {
    @EnvironmentObject private var browser: BrowserStore
    let ids: Set<UUID>
    var finish: () -> Void = {}

    var body: some View {
        Menu("Move to Tab Group", systemImage: "square.on.square") {
            Button("Tabs") { move(to: nil) }
            ForEach(browser.groups) { group in
                Button(group.name) { move(to: group.id) }
            }
        }
    }

    private func move(to group: UUID?) {
        browser.move(ids, toGroup: group)
        finish()
    }
}

private struct TabOptions: View {
    @EnvironmentObject private var browser: BrowserStore
    @Binding var tools: TabTools
    let page: TabSet
    let tabs: [BrowserTab]
    let show: (UUID?) -> Void
    var openSettings: (() -> Void)?
    var layout: Binding<String>?

    var body: some View {
        Menu("Tab options", systemImage: "ellipsis") {
            if let selection = tools.selection {
                let selected = selection.intersection(tabs.map(\.id))
                let eligible = tools.closable(tabs).intersection(selected)
                Section(selected.count == 1 ? "1 Tab Selected" : "\(selected.count) Tabs Selected") {
                    Button(eligible.count == 1 ? "Close 1 Tab" : "Close \(eligible.count) Tabs",
                           systemImage: "xmark", role: .destructive) {
                        browser.close(eligible)
                        tools.selection = nil
                    }
                    .disabled(eligible.isEmpty)
                    if !page.isPrivate {
                        MoveTabs(ids: selected) { tools.selection = nil }.disabled(selected.isEmpty)
                    }
                }
                Button("Done Selecting", systemImage: "checkmark") { tools.selection = nil }
            } else {
                if !page.isPrivate || !browser.privateIsLocked {
                    OrganizeTabs(tools: $tools)
                    Button("Select Tabs", systemImage: "checkmark.circle") {
                        tools.sorting = false
                        tools.selection = []
                    }
                    .disabled(tabs.isEmpty)
                    if !tools.closable(tabs).isEmpty {
                        Button(tools.closeTitle(tabs, page), systemImage: "xmark", role: .destructive) {
                            tools.asksToCloseAll = true
                        }
                    }
                }
                if !page.isPrivate {
                    Button("Recently Closed", systemImage: "arrow.uturn.backward.square") { tools.showsClosed = true }
                }
                Section {
                    Button("New Tab Group", systemImage: "plus.square.on.square") { tools.group.edit() }
                    Picker(selection: Binding { page.isPrivate ? browser.currentGroup : page.group } set: { id in
                        browser.show(group: id)
                        show(id)
                    }) {
                        Text("Tabs").tag(UUID?.none)
                        ForEach(browser.groups) { Text($0.name).tag(UUID?.some($0.id)) }
                    } label: {
                        Label("Tab Groups", systemImage: "square.on.square")
                    }
                    .pickerStyle(.menu)
                    if let group = browser.groups.first(where: { $0.id == page.group }) {
                        GroupActions(group: group, edit: $tools.group)
                    }
                }
                if let openSettings {
                    Section {
                        if let layout {
                            choice("Tab Layout", layout, ToolbarOptions.tabLayouts).pickerStyle(.inline)
                        }
                        Button(ToolbarButton.settings.title, systemImage: ToolbarButton.settings.symbol,
                               action: openSettings)
                    }
                }
            }
        }
        .help("Tab options")
    }
}

private struct TabDialogs: ViewModifier {
    @EnvironmentObject private var browser: BrowserStore
    @Binding var tools: TabTools
    let page: TabSet
    let tabs: [BrowserTab]
    let finish: () -> Void
    let show: (UUID?) -> Void

    func body(content: Content) -> some View {
        let title = tools.closeTitle(tabs, page)
        let confirm = Button(title, role: .destructive) { browser.close(tools.closable(tabs)) }
        content
            .safeAreaInset(edge: .top) { TabSearch(tools: $tools) }
            .onChange(of: page) { tools = TabTools() }
            .onChange(of: browser.privateIsLocked) { if page.isPrivate { tools = TabTools() } }
            .onChange(of: tools.query) { if tools.selection != nil { tools.selection = [] } }
            .onChange(of: tabs.map(\.id)) { if tools.pulledToClose { tools.pulledToClose = false } }
            .sheet(isPresented: $tools.showsClosed) {
                LibraryView(selection: .recentlyClosed, didRecover: finish)
            }
            .modifier(GroupDialogs(edit: $tools.group, show: show))
            .confirmationDialog(title + "?", isPresented: $tools.asksToCloseAll, titleVisibility: .visible) {
                confirm
            }
            .alert(title + "?", isPresented: $tools.pulledToClose) {
                Button("Cancel", role: .cancel) {}
                confirm
            } message: {
                if page.isPrivate {
                    Text("Closed private tabs can’t be reopened.")
                } else if tabs.contains(where: \.isPinned) {
                    Text("Pinned tabs stay open.")
                }
            }
    }
}

private struct OrganizeTabs: View {
    @Binding var tools: TabTools
    var body: some View {
        Button("Search Tabs", systemImage: "magnifyingglass") {
            tools.search = ""
            tools.sorting = false
        }
        Button(tools.sorting ? "Done Reordering" : "Reorder Tabs", systemImage: "arrow.up.arrow.down") {
            tools.sorting.toggle()
        }
    }
}

private struct TabActions: ViewModifier {
    @EnvironmentObject private var browser: BrowserStore
    let tab: BrowserTab
    let sorting: Bool
    var supportsSplit = false
    let finish: () -> Void

    func body(content: Content) -> some View {
        Group {
            if sorting {
                content
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "line.3.horizontal").padding(8)
                            .background(.regularMaterial, in: Circle()).accessibilityHidden(true)
                    }
                    .draggable(tab.id.uuidString) {
                        Image(systemName: "square.on.square").padding().background(.regularMaterial, in: Circle())
                    }
                    .dropDestination(for: String.self) { items, _ in
                        guard let value = items.first, let id = UUID(uuidString: value) else { return false }
                        return browser.reorder(id, onto: tab.id)
                    }
            } else {
                content.contextMenu {
                    if !tab.isPrivate {
                        MoveTabs(ids: [tab.id])
                        Button(tab.isPinned ? "Unpin Tab" : "Pin Tab", systemImage: tab.isPinned ? "pin.slash" : "pin") {
                            browser.togglePin(tab)
                        }
                    }
                    if supportsSplit {
                        Button("Open in Split View", systemImage: "rectangle.split.2x1") {
                            browser.openInSplitView(tab)
                            finish()
                        }
                    }
                    moves
                    Button("Close Tab", systemImage: "xmark") { browser.close(tab) }
                }
            }
        }
        .accessibilityActions { moves }
    }

    @ViewBuilder private var moves: some View {
        let peers = browser.siblings(of: tab).filter { $0.isPinned == tab.isPinned }
        if let index = peers.firstIndex(where: { $0.id == tab.id }) {
            if index > 0 {
                Button("Move Earlier", systemImage: "arrow.up") { browser.reorder(tab.id, onto: peers[index - 1].id) }
            }
            if index + 1 < peers.count {
                Button("Move Later", systemImage: "arrow.down") { browser.reorder(tab.id, onto: peers[index + 1].id) }
            }
        }
    }
}

struct UndoCloseButton: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    var finish: () -> Void = {}

    var body: some View {
        let count = browser.undoTabs.count
        ZStack {
            if count > 0 {
                BrowserControl(title: count == 1 ? "Undo close tab" : "Undo close \(count) tabs",
                               symbol: "arrow.uturn.backward") {
                    browser.undoClose()
                    finish()
                }
                .floatingBrowserControl()
                .transition(XenonTheme.rise)
            }
        }
        .animation(motion, value: count)
    }
}

/// The open tabs as a plain list, for a Tabs button set to open one.
struct TabList: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State var page: TabSet
    @State private var tools = TabTools()
    let close: () -> Void

    private var showsPrivate: Bool { page.isPrivate }
    private func switchGroup(_ id: UUID?) { page = TabSet(isPrivate: false, group: id) }
    private var tabs: [BrowserTab] { browser.listedTabs(in: page, matching: tools.query) }

    var body: some View {
        NavigationStack {
            List {
                ForEach(tabs) { tab in
                    Button {
                        guard tools.shouldOpen(tab.id) else { return }
                        browser.select(tab)
                        close()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(tab.title).lineLimit(typeSize.isAccessibilitySize ? 4 : 1)
                                Text(tab.displayHost ?? tab.url?.absoluteString ?? "Start Page")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            }
                        } icon: {
                            if let selection = tools.selection {
                                Image(systemName: selection.contains(tab.id) ? "checkmark.circle.fill" : "circle")
                            } else {
                                Image(systemName: tab.isPinned ? "pin.fill" : tab.url == nil ? "house" : "globe")
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits((tools.selection?.contains(tab.id) ?? (tab.id == browser.selectedTabID)) ? .isSelected : [])
                    .listRowSeparator(.hidden)
                    .modifier(TabActions(tab: tab, sorting: false, finish: close))
                    .moveDisabled(!tools.sorting)
                    .deleteDisabled(tools.sorting || tools.selection != nil)
                }
                .onMove { [tabs] indices, destination in
                    guard let index = indices.first else { return }
                    let target = destination > index ? destination - 1 : destination
                    guard tabs.indices.contains(target) else { return }
                    browser.reorder(tabs[index].id, onto: tabs[target].id)
                }
                .onDelete { [tabs] offsets in
                    if let index = offsets.first { browser.close(tabs[index]) }
                }
            }
            .environment(\.editMode, .constant(tools.sorting ? .active : .inactive))
            .overlay {
                if showsPrivate, browser.privateIsLocked { PrivateLock() }
                else if tabs.isEmpty && !tools.query.isEmpty { ContentUnavailableView.search(text: tools.query) }
            }
            .safeAreaInset(edge: .bottom) {
                if !showsPrivate { UndoCloseButton(finish: close) }
            }
            .modifier(TabDialogs(tools: $tools, page: page, tabs: tabs, finish: close, show: switchGroup))
            .navigationTitle(showsPrivate ? "Private Tabs" : browser.groups.first { $0.id == page.group }?.name ?? "Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .statusClusterInCorner()
            .toolbar {
                ToolbarItemGroup(placement: .cancellationAction) {
                    TabOptions(tools: $tools, page: page, tabs: tabs, show: switchGroup)
                    BrowserControl(title: showsPrivate ? "Show regular tabs" : "Show private tabs",
                                   symbol: showsPrivate ? "hand.raised.fill" : "hand.raised") {
                        page = TabSet(isPrivate: !showsPrivate, group: browser.currentGroup)
                    }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    BrowserControl(title: showsPrivate ? "New private tab" : "New tab", symbol: "plus") {
                        browser.newTab(in: page)
                        close()
                    }
                    BrowserControl(title: "Close", symbol: "xmark", action: close)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct TabCard: View {
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    let shape: PageShape
    let stacked: Bool
    let focused: Bool
    let supportsSplit: Bool
    let sorting: Bool
    /// Whether the card is picked while tabs are being selected; `nil` outside that mode.
    let marked: Bool?
    /// Whether the tab's page is in flight between the screen and this card, which stays empty meanwhile.
    let flying: Bool
    let finish: () -> Void
    /// Takes where the card's page is, in the overview's coordinates.
    let place: (CGRect) -> Void
    let select: () -> Void
    @Environment(\.browserAnimation) private var motion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var iconSize: CGFloat = 16
    /// Distance along the dismissal axis, up in the stack and left in the grid.
    @State private var swipe: CGFloat = 0
    /// Where on the card the finger took hold. The card turns about it, so that part leads and the rest trails.
    @State private var grip = UnitPoint.center
    @State private var size = CGSize(width: 1, height: 1)

    private var title: String { tab.title }
    private var travel: CGFloat { max(1, stacked ? size.height : size.width) }

    /// The card goes with the finger, and closes its tab once let go most of the way out or flicked.
    private func swiped(from start: CGPoint, to offset: CGFloat, speed: CGFloat, ended: Bool) {
        grip = UnitPoint(x: start.x / size.width, y: start.y / size.height)
        guard ended else { return swipe = offset }
        guard offset < -travel * 0.4 || speed < -600 else { return withAnimation(motion) { swipe = 0 } }
        // The tab closes as it is let go, so the cards left move into place while this one goes.
        browser.close(tab)
    }

    var body: some View {
        Button(action: select) {
            VStack(spacing: 8) {
                if stacked {
                    caption
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 12)
                        .padding(.trailing, max(44, size.width * 0.22))
                        .frame(minHeight: 36)
                }
                // Cards keep the shape of the whole display, like the pages they show.
                Color.clear
                    .aspectRatio(shape.screen.width / shape.screen.height, contentMode: .fit)
                    .overlay(alignment: .topLeading) {
                        GeometryReader { card in
                            TabPreview(tab: tab, shape: shape, stacked: stacked)
                                .flown(to: CGRect(origin: .zero, size: card.size),
                                       from: CGRect(origin: .zero, size: shape.screen.size))
                                .frame(width: card.size.width, height: card.size.height, alignment: .topLeading)
                        }
                    }
                    // A start page is the colour of the overview behind it.
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(uiColor: .separator)) }
                    .shadow(color: .black.opacity(stacked ? 0.2 : 0), radius: stacked ? 16 : 0, y: 6)
                    .opacity(flying ? 0 : 1)
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(TabOverview.space)) }, action: place)
                if !stacked { caption }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.isPrivate ? "Private tab, " + title : title)
        .accessibilityValue(tab.isPinned ? "Pinned" : "")
        .accessibilityAddTraits(marked ?? (tab.id == browser.selectedTabID) ? .isSelected : [])
        .help(title)
        .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
        .gesture(TabPan(axis: stacked ? .vertical : .horizontal, enabled: marked == nil && !sorting, action: swiped))
        .overlay(alignment: stacked ? .topLeading : .topTrailing) {
            if let marked {
                Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(marked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                    .offset(y: stacked ? 48 : 0)
            } else if !sorting && focused {
                closeButton
                    .offset(x: stacked ? 4 : 14, y: stacked ? 48 : -14)
            }
        }
        .modifier(TabActions(tab: tab, sorting: sorting, supportsSplit: supportsSplit, finish: finish))
        // Held at the top, the top goes first; held at the bottom, the bottom; held in the middle, it stays level.
        .rotationEffect(.degrees(stacked ? 0 : 15 * swipe / travel * (1 - 2 * grip.y)), anchor: grip)
        .offset(x: stacked ? 0 : swipe, y: stacked ? swipe : 0)
        .opacity(stacked ? 1 : 1 + Double(swipe / travel))
    }

    private var caption: some View {
        // The symbols take the title's size, so large text grows them beside it instead of over it.
        HStack(spacing: 6) {
            if focused && tab.isPinned { Image(systemName: "pin.fill").foregroundStyle(.tint) }
            favicon.frame(width: iconSize, height: iconSize).accessibilityHidden(true)
            Text(title).lineLimit(typeSize.isAccessibilitySize ? 3 : 1).opacity(focused ? 1 : 0)
        }
        .font(stacked ? .subheadline.weight(.semibold) : .footnote.weight(.medium))
    }

    /// A solid circle on the card's corner.
    private var closeButton: some View {
        let closeTitle = (tab.isPrivate ? "Close private tab, " : "Close ") + title
        return Button {
            browser.close(tab)
        } label: {
            Image(systemName: "xmark")
                .font(.caption2.weight(.heavy))
                .foregroundStyle(stacked ? Color.primary : Color(uiColor: .systemBackground))
                .frame(width: 22, height: 22)
                .background(stacked ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.primary), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(closeTitle)
        .help(closeTitle)
    }

    @ViewBuilder private var favicon: some View {
        if tab.isPrivate {
            Image(systemName: "hand.raised").foregroundStyle(.secondary)
        } else if let url = tab.faviconURL {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: { Image(systemName: "globe") }
        } else {
            Image(systemName: tab.url == nil ? "square.on.square" : "globe")
                .foregroundStyle(.secondary)
        }
    }
}

/// Choose the axis before the outer group pager begins. Only browsing accepts both directions.
private struct TabPan: UIGestureRecognizerRepresentable {
    let axis: Axis
    var browsing = false
    var enabled = true
    let action: (CGPoint, CGFloat, CGFloat, Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.axis = axis
        context.coordinator.browsing = browsing
        pan.isEnabled = enabled
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let held = context.coordinator
        let delta = pan.translation(in: nil)
        let velocity = pan.velocity(in: nil)
        let offset = browsing ? delta.x : min(0, axis == .vertical ? delta.y : delta.x)
        switch pan.state {
        // The view has not moved yet, so this is a point on it.
        case .began: held.start = context.converter.localLocation
        case .changed: action(held.start, offset, 0, false)
        case .ended: action(held.start, offset, axis == .vertical ? velocity.y : velocity.x, true)
        case .cancelled, .failed: action(held.start, 0, 0, true)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start = CGPoint.zero
        var axis = Axis.horizontal
        var browsing = false

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            if axis == .vertical { return velocity.y < 0 && abs(velocity.y) > abs(velocity.x) }
            return (browsing || velocity.x < 0) && abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }
    }
}
