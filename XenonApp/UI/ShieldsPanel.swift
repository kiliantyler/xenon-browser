import SwiftUI
import XenonCore

struct ShieldsPanel: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var tab: BrowserTab
    @State private var showsDetails = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: Binding(get: { browser.shieldsAreEnabled(for: tab.url) },
                                         set: { _ in browser.toggleShields(for: tab) })) {
                        Label(tab.url?.host ?? "New Tab", systemImage: "shield.lefthalf.filled")
                    }
                    .disabled(tab.url?.host == nil || browser.preferences.privacy.shieldLevel == .off)
                    LabeledContent("Blocked on this page", value: "—")
                    LabeledContent("Domains connected", value: "—")
                    LabeledContent("Blocked since install", value: "—")
                }
                .listRowSeparator(.hidden)
                .listSectionSeparator(.hidden)
                Section {
                    DisclosureGroup(isExpanded: $showsDetails) {
                        PrivacyControls()
                        if let error = browser.privacyError { Text(error).foregroundStyle(.red) }
                    } label: {
                        Label("Protection details", systemImage: "slider.horizontal.3")
                            .accessibilityLabel("Show protection details")
                    }
                }
                .listRowSeparator(.hidden)
                .listSectionSeparator(.hidden)
            }
            .navigationTitle("Shields")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    BrowserControl(title: "Close", symbol: "xmark") { dismiss() }
                }
            }
        }
    }
}

// The settings form and the per-site sheet edit the same global protections.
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
