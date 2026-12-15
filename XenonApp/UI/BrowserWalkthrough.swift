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
    @State private var step = Step.welcome

    private enum Step: Int, CaseIterable {
        case welcome, search, privacy, tabs

        var title: String {
            switch self {
            case .welcome: "Welcome to Xenon"
            case .search: "Search your way"
            case .privacy: "Fewer distractions"
            case .tabs: "Find your tabs"
            }
        }

        var detail: String {
            switch self {
            case .welcome: "Search or open a site from the address bar. Swipe across it to switch tabs without leaving the page."
            case .search: "Choose where your searches go. You can change this anytime in Settings."
            case .privacy: "Xenon can block ads and trackers. If a site needs an exception, tap the sliders in the address bar."
            case .tabs: "Tap the tab count to see your pages. Open the Tabs menu and choose Search Tabs to find one by title or address."
            }
        }
    }

    var body: some View {
        GeometryReader { space in
            let compact = space.size.height < 470 && space.size.width > 540
            let height = compact ? space.size.height : min(360, max(148, space.size.height * 0.37))
            let layout = compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                illustration
                    .frame(maxWidth: .infinity)
                    .frame(width: compact ? space.size.width * 0.36 : nil, height: height)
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
                    navigation
                }
                .padding(.top, compact ? 48 : 0)
            }
            .animation(motion, value: step)
            .background(alignment: .top) {
                theme.horizon(markSize: StartPageMark.side, centerY: height / 2 + space.safeAreaInsets.top)
                    .frame(width: compact ? space.size.width * 0.36 : nil, height: height + space.safeAreaInsets.top + 26)
                    .mask(LinearGradient(colors: [.black, .black, compact ? .clear : .black], startPoint: .leading, endPoint: .trailing))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .ignoresSafeArea()
            }
            .overlay(alignment: .topTrailing) {
                BrowserControl(title: "Skip walkthrough", symbol: "xmark") { dismiss() }
                    .floatingBrowserControl(in: Circle())
                    .padding(12)
            }
        }
        .foregroundStyle(theme.ink)
        .background(theme.startCanvas(sparse: true).ignoresSafeArea())
        .statusClusterInCorner()
    }

    @ViewBuilder private var illustration: some View {
        if step == .welcome {
            StartPageMark()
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
                if browser.profile.isTestFlight {
                    Label(ToolbarButton.feedbackTip, systemImage: ToolbarButton.feedback.symbol)
                        .font(.subheadline.weight(.medium))
                        .onAppear { browser.profile.acknowledgeFeedbackTip() }
                }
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
        HStack {
            BrowserControl(title: "Back", symbol: "chevron.backward") {
                step = Step(rawValue: step.rawValue - 1) ?? .welcome
            }
            .floatingBrowserControl(in: Circle())
            .padding(6)
            .opacity(step == .welcome ? 0 : 1)
            .disabled(step == .welcome)
            .accessibilityHidden(step == .welcome)
            Spacer()
            HStack(spacing: 7) {
                ForEach(Step.allCases, id: \.self) { item in
                    Capsule().fill(item == step ? theme.tint : theme.ink.opacity(0.25))
                        .frame(width: item == step ? 22 : 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Spacer()
            BrowserControl(title: step == .tabs ? "Finish walkthrough" : "Next",
                           symbol: step == .tabs ? "checkmark" : "arrow.forward") {
                if let next = Step(rawValue: step.rawValue + 1) { step = next } else { dismiss() }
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
