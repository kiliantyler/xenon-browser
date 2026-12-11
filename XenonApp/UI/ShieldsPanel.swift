import SwiftUI
import XenonCore

/// What one site is shown with: its content blockers, dark page, zoom and layout.
struct SiteSettingsPanel: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var tab: BrowserTab
    var onReportProblem: (() -> Void)?
    @State private var showsDetails = false

    private var site: SiteSettings { browser.site(for: tab.url) }

    private func binding<Value>(_ key: WritableKeyPath<SiteSettings, Value>) -> Binding<Value> {
        Binding { site[keyPath: key] } set: { value in browser.updateSite(for: tab.url) { $0[keyPath: key] = value } }
    }

    var body: some View {
        NavigationStack {
            List {
                Section(tab.displayHost ?? "") {
                    Toggle(isOn: Binding(get: { browser.shieldsAreEnabled(for: tab.url) },
                                         set: { _ in browser.toggleShields(for: tab) })) {
                        Label("Content Blockers", systemImage: "shield.lefthalf.filled")
                    }
                    .disabled(browser.preferences.privacy.shieldLevel == .off)
                    Picker(selection: binding(\.darkPage)) {
                        Text("Default").tag(Bool?.none)
                        Text("On").tag(Bool?.some(true))
                        Text("Off").tag(Bool?.some(false))
                    } label: {
                        Label("Dark Page", systemImage: "moon")
                    }
                    Picker(selection: binding(\.zoom)) {
                        Text("Default").tag(Double?.none)
                        ForEach(BrowserTab.zoomSteps, id: \.self) { Text($0.formatted(.percent)).tag(Double?.some($0)) }
                    } label: {
                        Label("Page Zoom", systemImage: "plus.magnifyingglass")
                    }
                    Picker(selection: binding(\.clearCamera)) {
                        Text("Default").tag(Bool?.none)
                        Text("On").tag(Bool?.some(true))
                        Text("Off").tag(Bool?.some(false))
                    } label: {
                        Label("Move Buttons Clear of Camera", systemImage: "camera.metering.none")
                    }
                    Toggle(isOn: Binding { site.desktop == true } set: { on in
                        browser.updateSite(for: tab.url) { $0.desktop = on ? true : nil }
                    }) {
                        Label("Request Desktop Website", systemImage: "desktopcomputer")
                    }
                }
                Section {
                    DisclosureGroup(isExpanded: $showsDetails) {
                        PrivacyControls()
                        if let error = browser.privacyError { Text(error).foregroundStyle(.red) }
                    } label: {
                        Label("Protection details", systemImage: "slider.horizontal.3")
                            .accessibilityLabel("Show protection details")
                    }
                }
                if let onReportProblem {
                    Section {
                        Button {
                            onReportProblem()
                        } label: {
                            Label("Report a Problem with This Page", systemImage: "exclamationmark.bubble")
                        }
                    }
                }
            }
            .navigationTitle("Website Settings")
            .navigationBarTitleDisplayMode(.inline)
            .statusClusterInCorner()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    BrowserControl(title: "Close", symbol: "xmark") { dismiss() }
                }
            }
        }
    }
}

/// The protections every site gets. Settings shows them as Filter Lists; a site's sheet repeats them.
struct PrivacyControls: View {
    @EnvironmentObject private var browser: BrowserStore

    var body: some View {
        Group {
            Picker("Protection level", selection: $browser.preferences.privacy.shieldLevel) {
                ForEach(ShieldLevel.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Block ads", isOn: $browser.preferences.privacy.blockAds)
            Toggle("Block trackers", isOn: $browser.preferences.privacy.blockTrackers)
            Toggle("Block third-party cookies", isOn: $browser.preferences.privacy.blockThirdPartyCookies)
            Toggle("Fingerprint protection", isOn: $browser.preferences.privacy.blockFingerprinting)
            Toggle("Upgrade connections to HTTPS", isOn: $browser.preferences.privacy.upgradeConnections)
            Toggle("Block all scripts", isOn: $browser.preferences.privacy.blockScripts)
            Toggle("Global Privacy Control", isOn: $browser.preferences.privacy.sendGlobalPrivacyControl)
            Toggle("Do Not Track", isOn: $browser.preferences.privacy.sendDoNotTrack)
        }
    }
}

extension ShieldLevel {
    var title: String { rawValue.capitalized }
}
