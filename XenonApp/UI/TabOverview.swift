import SwiftUI

/// Every open tab as a card, big enough to tell apart. Private tabs have their own side.
struct TabOverview: View {
    @EnvironmentObject private var browser: BrowserStore
    let supportsSplit: Bool
    let close: () -> Void
    @State var showsPrivate: Bool
    /// The tabs picked while selecting; `nil` outside that mode.
    @State private var selection: Set<UUID>?
    @State private var namesGroup = false
    @State private var groupName = ""

    private var tabs: [BrowserTab] {
        showsPrivate ? browser.tabs.filter(\.isPrivate) : browser.tabs(inGroup: browser.currentGroup)
    }

    var body: some View {
        GeometryReader { proxy in
            // One tab gets a single large card; more share an adaptive grid.
            let columns = tabs.count == 1
                ? [GridItem(.fixed(min(260, proxy.size.width * 0.54)))]
                : [GridItem(.adaptive(minimum: 150, maximum: 230), spacing: 18)]
            ScrollView {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(tabs) { tab in
                        TabCard(tab: tab, aspect: screenAspect(proxy), supportsSplit: supportsSplit,
                                marked: selection?.contains(tab.id), finish: close) {
                            if selection != nil {
                                selection?.formSymmetricDifference([tab.id])
                            } else {
                                browser.select(tab)
                                close()
                            }
                        }
                    }
                }
                .padding(.horizontal, 34)
                .padding(.top, 16)
                .padding(.bottom, 150)
            }
            .accessibilityIdentifier("browser.previewGrid")
            .overlay { if showsPrivate, browser.privateIsLocked { PrivateLock() } }
        }
        .overlay(alignment: .bottom) { bar }
        .background(XenonTheme.window.ignoresSafeArea())
        // Pinching the overview open goes back to the page.
        .simultaneousGesture(MagnifyGesture().onEnded { if $0.magnification > 1.25 { close() } })
        .alert("New Tab Group", isPresented: $namesGroup) {
            TextField("Name", text: $groupName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                showsPrivate = false
                browser.newGroup(named: groupName)
            }
        }
    }

    private var bar: some View {
        let count = browser.tabs(inGroup: browser.currentGroup).count
        let group = browser.groups.first { $0.id == browser.currentGroup }?.name
        return ZStack(alignment: .bottom) {
            options
                .labelStyle(.iconOnly)
                .frame(width: 52, height: 52)
                .floatingBrowserControl()
                .help("Tab options")
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Tabs", selection: $showsPrivate) {
                Text("Private").tag(true)
                Text(group ?? (count == 1 ? "1 Tab" : "\(count) Tabs")).tag(false)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .frame(width: 190)
            .padding(.bottom, 6)
            VStack(spacing: 12) {
                BrowserControl(title: showsPrivate ? "New private tab" : "New tab", symbol: "plus") {
                    browser.newTab(isPrivate: showsPrivate)
                    close()
                }
                .frame(width: 52, height: 52)
                .floatingBrowserControl()
                BrowserControl(title: "Close tab overview", symbol: "checkmark", action: close)
                    .frame(width: 52, height: 52)
                    .foregroundStyle(.white)
                    .background(.tint, in: Circle())
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 25)
        .padding(.bottom, 8)
    }

    private var options: some View {
        Menu("Tab options", systemImage: "ellipsis") {
            if let selection {
                Section(selection.count == 1 ? "1 Tab Selected" : "\(selection.count) Tabs Selected") {
                    Button("Close Tabs", systemImage: "xmark", role: .destructive) {
                        browser.close(selection)
                        self.selection = nil
                    }
                    if !showsPrivate {
                        Menu("Move to Tab Group", systemImage: "square.on.square") {
                            Button("Tabs") { move(selection, to: nil) }
                            ForEach(browser.groups) { group in
                                Button(group.name) { move(selection, to: group.id) }
                            }
                        }
                    }
                }
                .disabled(selection.isEmpty)
                Button("Done Selecting", systemImage: "checkmark") { self.selection = nil }
            } else {
                Button("New Tab Group", systemImage: "plus.square.on.square") {
                    groupName = ""
                    namesGroup = true
                }
                Picker(selection: Binding { browser.currentGroup } set: { group in
                    showsPrivate = false
                    browser.show(group: group)
                }) {
                    Text("Tabs").tag(UUID?.none)
                    ForEach(browser.groups) { Text($0.name).tag(UUID?.some($0.id)) }
                } label: {
                    Label("Tab Groups", systemImage: "square.on.square")
                }
                .pickerStyle(.menu)
                if !showsPrivate, let group = browser.currentGroup {
                    Button("Delete Tab Group", systemImage: "trash", role: .destructive) {
                        browser.deleteGroup(group)
                    }
                }
                Button("Select Tabs", systemImage: "checkmark.circle") { selection = [] }
            }
        }
    }

    private func move(_ tabs: Set<UUID>, to group: UUID?) {
        browser.move(tabs, toGroup: group)
        selection = nil
    }

    /// Cards keep the shape of the whole display, like the pages they show.
    private func screenAspect(_ proxy: GeometryProxy) -> CGFloat {
        let insets = proxy.safeAreaInsets
        return proxy.size.width / max(1, proxy.size.height + insets.top + insets.bottom)
    }
}

/// The open tabs as a plain list, for a Tabs button set to open one.
struct TabList: View {
    @EnvironmentObject private var browser: BrowserStore
    @State var showsPrivate: Bool
    let close: () -> Void

    private var tabs: [BrowserTab] {
        showsPrivate ? browser.tabs.filter(\.isPrivate) : browser.tabs(inGroup: browser.currentGroup)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(tabs) { tab in
                    Button {
                        browser.select(tab)
                        close()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(tab.title).lineLimit(1)
                                Text(tab.displayHost ?? "Start Page").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: tab.id == browser.selectedTabID ? "checkmark" : tab.url == nil ? "house" : "globe")
                        }
                    }
                    .foregroundStyle(.primary)
                    .listRowSeparator(.hidden)
                }
                .onDelete { offsets in browser.close(Set(offsets.map { tabs[$0].id })) }
            }
            .overlay { if showsPrivate, browser.privateIsLocked { PrivateLock() } }
            .navigationTitle(showsPrivate ? "Private Tabs" : "Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .statusClusterInCorner()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    BrowserControl(title: showsPrivate ? "Show regular tabs" : "Show private tabs",
                                   symbol: showsPrivate ? "hand.raised.fill" : "hand.raised") { showsPrivate.toggle() }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    BrowserControl(title: showsPrivate ? "New private tab" : "New tab", symbol: "plus") {
                        browser.newTab(isPrivate: showsPrivate)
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
    let aspect: CGFloat
    let supportsSplit: Bool
    /// Whether the card is picked while tabs are being selected; `nil` outside that mode.
    let marked: Bool?
    let finish: () -> Void
    let select: () -> Void

    private var title: String { tab.title }

    var body: some View {
        Button(action: select) {
            VStack(spacing: 8) {
                Color(uiColor: .secondarySystemBackground)
                    .aspectRatio(aspect, contentMode: .fit)
                    .overlay(alignment: .top) { preview }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack(spacing: 6) {
                    favicon.frame(width: 16, height: 16).accessibilityHidden(true)
                    Text(title).font(.footnote.weight(.medium)).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.isPrivate ? "Private tab, " + title : title)
        .accessibilityAddTraits(marked ?? (tab.id == browser.selectedTabID) ? .isSelected : [])
        .help(title)
        .overlay(alignment: .topTrailing) {
            if let marked {
                Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(marked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            } else {
                closeButton
            }
        }
        .contextMenu {
            if supportsSplit {
                Button("Open in Split View", systemImage: "rectangle.split.2x1") {
                    browser.openInSplitView(tab)
                    finish()
                }
            }
            Button("Close Tab", systemImage: "xmark") { browser.close(tab) }
        }
    }

    @ViewBuilder private var preview: some View {
        if tab.url == nil {
            Image(systemName: "house").font(.largeTitle).foregroundStyle(.secondary).frame(maxHeight: .infinity)
        } else if let image = tab.pagePreview {
            Image(uiImage: image).resizable().scaledToFill()
                .accessibilityIdentifier("browser.pagePreview")
        } else {
            Image(systemName: "globe").font(.largeTitle).foregroundStyle(.secondary).frame(maxHeight: .infinity)
        }
    }

    private var closeButton: some View {
        let closeTitle = (tab.isPrivate ? "Close private tab, " : "Close ") + title
        return Button {
            browser.close(tab)
        } label: {
            Image(systemName: "xmark")
                .font(.caption.weight(.bold))
                .frame(width: 26, height: 26)
                .background(.regularMaterial, in: Circle())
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
