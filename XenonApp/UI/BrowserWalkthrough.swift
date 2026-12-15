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
    let feedbackOnly: Bool
    @State private var step: Step
    // Keep the step list stable while this presentation records that the lesson was seen.
    @State private var includesFeedback: Bool

    init(feedbackOnly: Bool = false, includesFeedback: Bool = true) {
        _includesFeedback = State(initialValue: includesFeedback)
        self.feedbackOnly = feedbackOnly
        _step = State(initialValue: feedbackOnly ? .feedback : .welcome)
    }

    private var steps: [Step] {
        Step.allCases.filter { $0 != .feedback || (includesFeedback && browser.profile.isTestFlight) }
    }

    private enum Step: Int, CaseIterable {
        case welcome, feedback, search, privacy, tabs

        var title: String {
            switch self {
            case .welcome: "Welcome to Xenon"
            case .feedback: "Send feedback"
            case .search: "Search your way"
            case .privacy: "Fewer distractions"
            case .tabs: "Find your tabs"
            }
        }

        var detail: String {
            switch self {
            case .welcome: "Search or open a site from the address bar. Swipe across it to switch tabs without leaving the page."
            case .feedback: "Tap the speech bubble in the side toolbar to report a problem with a page or share an idea for Xenon."
            case .search: "Choose where your searches go. You can change this anytime in Settings."
            case .privacy: "Xenon can block ads and trackers. If a site needs an exception, tap the sliders in the address bar."
            case .tabs: "Tap the tab count to see your pages. Open the Tabs menu and choose Search Tabs to find one by title or address."
            }
        }
    }

    var body: some View {
        GeometryReader { space in
            let compact = space.size.height < (feedbackOnly ? 380 : 470) && space.size.width > 540
            let artworkWidth = compact ? space.size.width * 0.36 : nil
            let height = compact ? space.size.height : min(360, max(148, space.size.height * (feedbackOnly ? 0.5 : 0.37)))
            let layout = compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                illustration(width: artworkWidth ?? space.size.width)
                    .frame(maxWidth: .infinity)
                    .frame(width: artworkWidth, height: height)
                VStack(spacing: 0) {
                    ScrollView {
                        lesson
                            .frame(maxWidth: 440)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .id(step)
                    if !feedbackOnly { navigation }
                }
                .padding(.top, compact ? 48 : 0)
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
                BrowserControl(title: feedbackOnly ? "Dismiss feedback tip" : "Skip walkthrough", symbol: "xmark") {
                    browser.profile.acknowledgeFeedbackTip()
                    dismiss()
                }
                .floatingBrowserControl(in: Circle())
                .padding(12)
            }
        }
        .foregroundStyle(theme.ink)
        .background {
            if feedbackOnly { theme.canvas.ignoresSafeArea() }
            else { theme.startCanvas(sparse: true).ignoresSafeArea() }
        }
        .statusClusterInCorner()
    }

    @ViewBuilder private func illustration(width: CGFloat) -> some View {
        if step == .welcome {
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

    private var lesson: some View {
        VStack(spacing: 14) {
            Text(step.title)
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(step.detail)
                .font(.body).lineSpacing(3)
                .foregroundStyle(theme.ink.opacity(0.8))
            switch step {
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

    private var navigation: some View {
        let index = steps.firstIndex(of: step) ?? 0
        return HStack {
            BrowserControl(title: "Back", symbol: "chevron.backward") {
                step = steps[max(0, index - 1)]
            }
            .floatingBrowserControl(in: Circle())
            .padding(6)
            .opacity(step == .welcome ? 0 : 1)
            .disabled(step == .welcome)
            .accessibilityHidden(step == .welcome)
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
            BrowserControl(title: step == .tabs ? "Finish walkthrough" : "Next",
                           symbol: step == .tabs ? "checkmark" : "arrow.forward") {
                if index + 1 < steps.count { step = steps[index + 1] } else { dismiss() }
            }
            .foregroundStyle(.white)
            .padding(6)
            .background(theme.badgeGradient(isPrivate: false), in: Circle())
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 12)
        .frame(maxWidth: 464)
        .sensoryFeedback(.impact(weight: .light), trigger: step)
    }
}
