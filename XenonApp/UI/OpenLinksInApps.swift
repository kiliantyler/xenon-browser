import SwiftUI
import XenonCore

/// Asks whether a link, and the links like it, open in another app.
struct LinkPromptCard: View {
    @ObservedObject var tab: BrowserTab
    let prompt: LinkPrompt
    @EnvironmentObject private var browser: BrowserStore
    @State private var chosen: String?
    @State private var failed = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var app: LinkApp? { prompt.apps.first { $0.name == chosen } ?? prompt.apps.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(url: app?.icon, initial: app?.name.prefix(1).uppercased() ?? "↗", size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    question.fixedSize(horizontal: false, vertical: true)
                    if prompt.apps.count > 1, !failed {
                        Picker("App", selection: Binding { app?.name ?? "" } set: { chosen = $0 }) {
                            ForEach(prompt.apps) { Text($0.name).tag($0.name) }
                        }
                        .labelsHidden()
                        .padding(.leading, -12)
                    }
                }
                Spacer(minLength: 0)
                BrowserControl(title: "Close", symbol: "xmark") { tab.linkPrompt = nil }
                    .padding(-10)
            }
            if !failed {
                // The three answers are words: no icon tells Once from Always. Large text stacks them, each whole.
                let large = typeSize.isAccessibilitySize
                let answers = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                answers {
                    Button("Open Once") { open(always: false) }.buttonStyle(.borderedProminent)
                        .accessibilityHint("Opens this link in \(app?.name ?? "the app") this time only")
                    // A private tab's answer is not kept, so it has only the one.
                    if !tab.isPrivate {
                        Button("Always Open") { open(always: true) }
                            .accessibilityHint("Opens these links in \(app?.name ?? "the app") from now on")
                        Button("Never") {
                            if browser.linkRules.canAnswer(prompt) {
                                browser.linkRules.remember(opens: false, in: app, for: prompt)
                            }
                            tab.linkPrompt = nil
                        }
                        .accessibilityHint("Keeps these links in Xenon from now on")
                    }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .lineLimit(large ? nil : 1)
            }
        }
        .padding(16)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.13), radius: 8, y: 2)
        .padding(12)
    }

    private var question: Text {
        let name = app?.name ?? "another app"
        if failed { return Text(app == nil ? "No app opened this link." : "\(name) did not open this link.") }
        return prompt.isScheme
            ? Text("Open \(Text(prompt.key + "://").bold()) links in \(name)?")
            : Text("Open links to \(Text(prompt.key).bold()) in \(name)?")
    }

    private func open(always: Bool) {
        Task {
            guard tab.linkPrompt == prompt, browser.linkRules.canAnswer(prompt) else { return }
            if await !browser.open(prompt, in: app, always: always) {
                failed = true
                try? await Task.sleep(for: .seconds(4))
            }
            if tab.linkPrompt == prompt { tab.linkPrompt = nil }
        }
    }
}

/// Settings: which links leave Xenon for another app.
struct OpenLinksSettings: View {
    @EnvironmentObject private var browser: BrowserStore
    @State private var confirmsReset = false

    var body: some View {
        Form {
            NavigationLink("Apps to Offer") { AppsToOffer().settingsPage("Apps to Offer") }
            Section {
                ForEach(browser.linkRules.sites.keys.sorted(), id: \.self) { site in
                    let rule = browser.linkRules.sites[site]
                    answer(site, choice: Binding { browser.linkRules.sites[site]?.choice ?? .ask }
                           set: { browser.linkRules.setSiteChoice($0, for: site) },
                           yes: "Open in \(rule?.app ?? "App")", no: "Open in Xenon")
                }
                .onDelete { rows in
                    let sites = browser.linkRules.sites.keys.sorted()
                    rows.forEach { browser.linkRules.sites[sites[$0]] = nil }
                }
                others($browser.linkRules.otherSites)
            } header: {
                Text("Universal Links")
            } footer: {
                Text(Self.note(browser.linkRules.otherSites, asks: "before opening a link in an app it offers"))
            }
            Section {
                ForEach(browser.linkRules.schemes.keys.sorted(), id: \.self) { scheme in
                    answer("\(scheme)://",
                           choice: Binding { browser.linkRules.schemes[scheme] ?? .ask }
                               set: { browser.linkRules.setSchemeChoice($0, for: scheme) },
                           yes: "Allow", no: "Deny")
                }
                .onDelete { rows in
                    let schemes = browser.linkRules.schemes.keys.sorted()
                    rows.forEach { browser.linkRules.schemes[schemes[$0]] = nil }
                }
                others($browser.linkRules.otherSchemes)
            } header: {
                Text("Deeplinks")
            } footer: {
                Text(Self.note(browser.linkRules.otherSchemes, asks: "before a page opens another app"))
            }
            Button("Reset All App Link Settings", systemImage: "arrow.counterclockwise", role: .destructive) {
                confirmsReset = true
            }
        }
        .task { browser.findInstalledApps() }
        .alert("Reset all app link settings?", isPresented: $confirmsReset) {
            Button("Reset All", role: .destructive) { browser.linkRules = LinkRules() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saved site and scheme choices and manual app offers will be removed.")
        }
    }

    private func answer(_ title: String, choice: Binding<LinkChoice>, yes: String, no: String) -> some View {
        Picker(title, selection: choice) {
            Text("Ask").tag(LinkChoice.ask)
            Text(yes).tag(LinkChoice.allow)
            Text(no).tag(LinkChoice.deny)
        }
    }

    private func others(_ choice: Binding<LinkChoice>) -> some View {
        LabeledContent("Other links") {
            Picker("Other links", selection: choice) {
                ForEach(LinkChoice.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    private static func note(_ choice: LinkChoice, asks: String) -> String {
        let behavior = switch choice {
        case .ask: "Xenon asks \(asks)."
        case .allow: "Xenon opens these in their app without asking."
        case .deny: "Xenon keeps these links to itself."
        }
        return behavior + " Swipe a setting right-to-left to remove."
    }
}

private struct AppsToOffer: View {
    @EnvironmentObject private var browser: BrowserStore
    @State private var search = ""

    var body: some View {
        List {
            Section {
                // An app that only names a scheme, like Mail, has no site to be offered for.
                ForEach(LinkApp.catalog.filter { !$0.sites.isEmpty && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }) { app in
                    let detected = browser.installedApps.contains(app.name)
                    Toggle(isOn: Binding { browser.linkRules.offers(app, installed: browser.installedApps) } set: { on in
                        // The same as what iOS reports needs no note of its own.
                        browser.linkRules.offered[app.name] = on == detected ? nil : on
                    }) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                Text(detected ? "Detected" : browser.linkRules.offered[app.name] == true
                                     ? "Manually offered" : "Not detected")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            IconTile(url: app.icon, initial: app.name.prefix(1).uppercased(), size: 32)
                        }
                    }
                }
            } header: {
                Text("iOS tells Xenon about only some installed apps. Turn on an app you have, and Xenon offers it "
                     + "for links to its site.")
                    .font(.footnote)
                    .textCase(nil)
            }
        }
        .searchable(text: $search)
        .task { browser.findInstalledApps() }
    }
}
