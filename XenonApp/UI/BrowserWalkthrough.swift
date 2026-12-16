import SwiftUI
import XenonCore

/// The same short introduction opens on first launch and from Settings → About.
/// Controls edit the live profile, so replay never restores factory defaults.
struct BrowserWalkthrough: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserTheme) private var theme
    @Environment(\.browserAnimation) private var motion
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ToolbarOptions.suggestionsKey) private var suggestions = true
    @AppStorage(ToolbarButton.key) private var storedButtons = ToolbarButton.standard
    @AppStorage(ToolbarOptions.rightKey) private var onRight = true
    private let highlights: [ReleaseNotes.Highlight]
    let feedbackOnly: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    @State private var controlBounds: [Step: CGRect] = [:]
    @State private var step: Step
    // Keep the step list stable while this presentation records that the lesson was seen.
    @State private var includesFeedback: Bool

    static func highlights(_ items: [ReleaseNotes.Highlight]) -> some View {
        BrowserWalkthrough(highlights: items)
    }

    init(feedbackOnly: Bool = false, includesFeedback: Bool = true, highlights: [ReleaseNotes.Highlight] = []) {
        self.highlights = highlights
        _includesFeedback = State(initialValue: includesFeedback)
        self.feedbackOnly = feedbackOnly
        _step = State(initialValue: highlights.first.map(Step.highlight) ?? (feedbackOnly ? .feedback : .welcome))
    }

    private var steps: [Step] {
        if !highlights.isEmpty { return highlights.map(Step.highlight) }
        return [Step.welcome, .feedback, .search, .privacy, .tabs].filter { $0 != .feedback || (includesFeedback && browser.profile.isTestFlight) }
    }

    private enum Step: Hashable {
        case welcome, feedback, search, privacy, tabs
        case highlight(ReleaseNotes.Highlight)

        var title: String {
            switch self {
            case .highlight(let item): item.title
            case .welcome: "Welcome to Xenon"
            case .feedback: "Send feedback"
            case .search: "Search your way"
            case .privacy: "Fewer distractions"
            case .tabs: "Find your tabs"
            }
        }

        var detail: String {
            switch self {
            case .highlight(let item): item.detail
            case .welcome: "Search or open a site from the address bar. Swipe across it to switch tabs without leaving the page."
            case .feedback: "Tap the speech bubble in the side toolbar to report a problem with a page or share an idea for Xenon."
            case .search: "Choose where your searches go. You can change this anytime in Settings."
            case .privacy: "Xenon can block ads and trackers. If a site needs an exception, tap the sliders in the address bar."
            case .tabs: "Tap the tab count to see your pages. Open the Tabs menu and choose Search Tabs to find one by title or address."
            }
        }
    }

    var body: some View {
        if highlights.isEmpty {
            content
        } else {
            content.presentationDetents(typeSize >= .xxLarge ? [.large] : [.height(570), .large])
        }
    }

    private var content: some View {
        GeometryReader { space in
            let compact = space.size.height < (feedbackOnly ? 380 : 470) && space.size.width > 540
            let artworkWidth = compact ? space.size.width * 0.36 : nil
            let ratio = highlights.isEmpty ? (feedbackOnly ? 0.5 : 0.37) : 0.29
            let height = compact ? space.size.height : min(360, max(148, space.size.height * ratio))
            let layout = compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            let page = { (item: Step) in
                layout {
                    illustration(item, width: artworkWidth ?? space.size.width)
                        .frame(maxWidth: .infinity)
                        .frame(width: artworkWidth, height: height)
                    VStack(spacing: 0) {
                        ScrollView {
                            lesson(item)
                                .frame(maxWidth: 440)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 12)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .id(item)
                        if !feedbackOnly && highlights.isEmpty { navigation }
                    }
                    .padding(.top, compact ? 48 : 0)
                }
            }
            Group {
                if highlights.isEmpty {
                    page(step)
                } else {
                    VStack(spacing: 0) {
                        TabView(selection: $step) {
                            ForEach(steps, id: \.self) { item in
                                page(item)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .coordinateSpace(name: item)
                                    .contentShape(Rectangle())
                                    .gesture(PageTap { point in
                                        guard step == item, controlBounds[item]?.contains(point) != true else { return }
                                        let fraction = point.x / space.size.width
                                        let position = direction == .rightToLeft ? 1 - fraction : fraction
                                        if position < 0.25 { move(-1) }
                                        if position > 0.75 { move(1) }
                                    })
                                    .accessibilityHidden(item != step)
                                    .tag(item)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        navigation
                    }
                }
            }
            .animation(motion, value: step)
            .background(alignment: .top) {
                theme.horizon(markSize: StartPageMark.side, centerY: height / 2 + space.safeAreaInsets.top)
                    .frame(width: artworkWidth, height: height + space.safeAreaInsets.top + 26)
                    .mask(LinearGradient(colors: [.black, .black, compact ? .clear : .black], startPoint: .leading, endPoint: .trailing))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .ignoresSafeArea()
            }
            .overlay(alignment: .topTrailing) {
                BrowserControl(dismissing: closeTitle) {
                    if highlights.isEmpty { browser.profile.acknowledgeFeedbackTip() }
                    dismiss()
                }
                .floatingBrowserControl(in: Circle())
                .padding(12)
            }
        }
        .foregroundStyle(theme.ink)
        .background {
            if feedbackOnly || !highlights.isEmpty { theme.canvas.ignoresSafeArea() }
            else { theme.startCanvas(sparse: true).ignoresSafeArea() }
        }
        .statusClusterInCorner()
    }

    private var closeTitle: String {
        if !highlights.isEmpty { return "Close What’s New" }
        return feedbackOnly ? "Dismiss feedback tip" : "Skip walkthrough"
    }

    @ViewBuilder private func illustration(_ step: Step, width: CGFloat) -> some View {
        if case .highlight(let item) = step {
            preview(item.preview)
                .frame(maxWidth: 270)
                .padding(.horizontal, 24)
                .accessibilityElement(children: .ignore)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else if step == .welcome {
            StartPageMark()
        } else if step == .feedback {
            let shown = ToolbarButton.fitting(storedButtons, room: ToolbarButton.limit + 1, testFlight: true).shown
            let offset = min(92, max(0, width / 2 - 40))
            ZStack {
                theme.headerMark(size: min(86, offset))
                ToolbarButton.preview(Array(shown.suffix(3)), bar: false, scale: 1, highlight: theme)
                    .padding(5)
                    .foregroundStyle(theme.ink)
                    .floatingBrowserControl()
                    .offset(x: onRight ? offset : -offset)
            }
            .accessibilityHidden(true)
            .onAppear { browser.profile.acknowledgeFeedbackTip() }
        } else {
            Image(systemName: step == .search ? "magnifyingglass" : step == .privacy ? "shield.lefthalf.filled" : ToolbarButton.tabs.symbol)
                .font(.system(size: 46, weight: .semibold, design: .rounded))
                .contentTransition(motion == nil ? .identity : .symbolEffect(.replace))
                .frame(width: 100, height: 100)
                .floatingBrowserControl(in: Circle())
                .accessibilityHidden(true)
        }
    }

    // A miniature site or tab list, drawn with the active theme and no browsing data.
    private func preview(_ kind: ReleaseNotes.Highlight.Preview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch kind {
            case .cookies:
                HStack {
                    Image(systemName: "hand.raised.fill").foregroundStyle(theme.tint)
                    Text("Cookie choices")
                }
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.tint)
                    Text("Optional cookies declined")
                }
                .font(.system(size: 13, weight: .medium))
            case .tabSearch:
                Label("garden", systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8).background(theme.ink.opacity(0.08), in: Capsule())
                HStack {
                    Image(systemName: "leaf.fill").foregroundStyle(theme.tint)
                    Text("City gardens")
                    Spacer()
                    Image(systemName: "arrow.up.forward")
                }
            }
        }
        .font(.system(size: 16, weight: .semibold, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.65)
        .padding(18)
        .background(theme.panel, in: .rect(cornerRadius: 22))
        .overlay(alignment: .topLeading) {
            theme.headerMark(size: 42).offset(x: -19, y: -21)
        }
        .shadow(color: theme.tint.opacity(0.22), radius: 14, y: 6)
        .id(kind)
    }

    private func lesson(_ step: Step) -> some View {
        VStack(spacing: 14) {
            if !highlights.isEmpty {
                Text("What’s New").font(.subheadline.bold()).foregroundStyle(theme.tint)
            }
            Text(step.title)
                .font(.system(highlights.isEmpty ? .largeTitle : .title, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(step.detail)
                .font(.body).lineSpacing(3)
                .foregroundStyle(theme.ink.opacity(0.8))
            switch step {
            case .highlight(let item):
                switch item.control {
                case .cookieAnswers:
                    CookiePopupToggle()
                        .multilineTextAlignment(.leading)
                        .padding(16).background(theme.panel, in: .rect(cornerRadius: 22))
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(step)) }) {
                            controlBounds[step] = $0
                        }
                case nil: EmptyView()
                }
            case .welcome:
                HStack {
                    Image(systemName: ToolbarButton.pageMenu.symbol)
                    Spacer()
                    Text("xenonbrowser.com").font(.callout.weight(.medium))
                    Spacer()
                    Image(systemName: "arrow.clockwise")
                }
                .padding(.horizontal, 18).frame(maxWidth: 318, minHeight: 50)
                .floatingBrowserControl()
                .accessibilityHidden(true)
                .padding(.top, 8)
            case .feedback:
                EmptyView()
            case .search:
                VStack(spacing: 12) {
                    LabeledContent {
                        enginePicker($browser.preferences.searchEngine)
                            .labelsHidden().pickerStyle(.menu)
                            .accessibilityIdentifier("Search Engine")
                    } label: {
                        Text("Search Engine").accessibilityHidden(true)
                    }
                    Divider()
                    Toggle("Search Suggestions", isOn: $suggestions)
                }
                .padding(16).background(theme.panel, in: .rect(cornerRadius: 22))
                Text("Suggestions send what you type to \(browser.preferences.searchEngine.displayName). They’re always off in private tabs.")
                    .font(.footnote)
                if browser.preferences.searchEngine == .kagi {
                    Text("Kagi requires a paid account. Sign in from Settings → Search.").font(.footnote)
                }
            case .privacy:
                VStack(spacing: 12) {
                    blockerToggle($browser.preferences.privacy.shieldLevel)
                    Divider()
                    CookiePopupToggle()
                }
                .multilineTextAlignment(.leading)
                .padding(16).background(theme.panel, in: .rect(cornerRadius: 22))
                Label("Private tabs keep visits out of History.", systemImage: "hand.raised.fill")
                    .font(.subheadline)
            case .tabs:
                if browser.defaultBrowser.eligible, browser.defaultBrowser.status != true {
                    Button(action: browser.openDefaultApps) {
                        Label("Make Xenon Your Default Browser", systemImage: "arrow.up.right")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .multilineTextAlignment(.center)
    }

    // A SwiftUI tap on the entire page can cancel a native switch before its value changes.
    // Observe the tap without taking it away from controls or vertical scrolling.
    private struct PageTap: UIGestureRecognizerRepresentable {
        let action: (CGPoint) -> Void

        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
                var view = touch.view
                while let current = view {
                    if current is UIControl { return false }
                    view = current.superview
                }
                return true
            }
        }

        func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

        func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
            let tap = UITapGestureRecognizer()
            tap.delegate = context.coordinator
            tap.cancelsTouchesInView = false
            return tap
        }

        func handleUIGestureRecognizerAction(_ tap: UITapGestureRecognizer, context: Context) {
            action(context.converter.localLocation)
        }
    }

    private func move(_ delta: Int) {
        guard let index = steps.firstIndex(of: step), steps.indices.contains(index + delta) else { return }
        step = steps[index + delta]
    }

    private var navigation: some View {
        let index = steps.firstIndex(of: step) ?? 0
        let last = index == steps.count - 1
        let finish = highlights.isEmpty ? "Finish walkthrough" : "Finish What’s New"
        return HStack {
            BrowserControl(title: "Back", symbol: "chevron.backward", feedback: .silent) {
                move(-1)
            }
            .floatingBrowserControl(in: Circle())
            .padding(6)
            .opacity(index == 0 ? 0 : 1)
            .disabled(index == 0)
            .accessibilityHidden(index == 0)
            Spacer()
            HStack(spacing: 7) {
                ForEach(steps, id: \.self) { item in
                    Capsule().fill(item == step ? theme.tint : theme.ink.opacity(0.25))
                        .frame(width: item == step ? 22 : 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(index + 1) of \(steps.count)")
            Spacer()
            BrowserControl(title: last ? finish : "Next",
                           symbol: last ? "checkmark" : "arrow.forward", feedback: .silent) {
                if last { dismiss() } else { move(1) }
            }
            .foregroundStyle(.white)
            .padding(6)
            .background(theme.badgeGradient(isPrivate: false), in: Circle())
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 12)
        .frame(maxWidth: 464)
    }
}
