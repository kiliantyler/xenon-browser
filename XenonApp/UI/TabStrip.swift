import SwiftUI

struct TabStrip: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    @Binding var isShowingSettings: Bool
    let supportsSplit: Bool
    let onSelect: () -> Void
    var onClose: (() -> Void)?
    var horizontal = false

    var body: some View {
        ScrollViewReader { reader in
            Group {
                if horizontal {
                    GeometryReader { proxy in
                        let width = max(110, (proxy.size.width - 24) / CGFloat(max(1, browser.tabs.count)))
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 0) { tabItems(width: width) }
                        }
                        .scrollIndicators(.hidden)
                        .background(.regularMaterial, in: Capsule())
                        .clipShape(Capsule())
                        .padding(.horizontal, 12)
                    }
                    .frame(height: 40)
                    .accessibilityLabel("Tab bar")
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text("Tabs").font(.largeTitle.bold())
                            Spacer()
                            BrowserControl(title: "New private tab", symbol: "hand.raised") {
                                browser.newTab(isPrivate: true)
                                finishSelection()
                            }
                            BrowserControl(title: "New tab", symbol: "plus") {
                                browser.newTab()
                                finishSelection()
                            }
                            if let onClose {
                                BrowserControl(title: "Close tab overview", symbol: "xmark", action: onClose)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, 18)
                        GeometryReader { proxy in
                            let minimum = min(240, max(140, (proxy.size.width - 46) / 2))
                            ScrollView {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 14)], spacing: 18) {
                                    tabItems()
                                }
                                .padding(.horizontal)
                                .padding(.bottom, 20)
                            }
                            .accessibilityIdentifier("browser.previewGrid")
                        }
                    }
                    .background(XenonTheme.window.ignoresSafeArea())
                }
            }
            .onChange(of: browser.selectedTabID, initial: true) { previous, id in
                guard let id else { return }
                withAnimation(previous == id ? nil : motion) { reader.scrollTo(id) }
            }
        }
    }

    private func tabItems(width: CGFloat? = nil) -> some View {
        ForEach(browser.tabs) { tab in
            TabItem(tab: tab, stripWidth: width, supportsSplit: supportsSplit,
                    settings: isShowingSettings && browser.selectedTabID == tab.id,
                    finishSplit: finishSelection) {
                browser.select(tab)
                finishSelection()
            }
            .id(tab.id)
        }
    }

    private func finishSelection() {
        isShowingSettings = false
        onSelect()
    }
}

private struct TabItem: View {
    @AppStorage(BrowserTab.previewSettingKey) private var showPreviews = true
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    let stripWidth: CGFloat?
    private var compact: Bool { stripWidth != nil }
    let supportsSplit: Bool
    let settings: Bool
    let finishSplit: () -> Void
    let select: () -> Void

    private var title: String { settings ? "Settings" : tab.title }
    private var isSelected: Bool { tab.id == browser.selectedTabID }

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 0) {
                    if isSelected { closeButton }
                    selectionButton
                }
                .frame(width: stripWidth, height: 36)
            } else {
                ZStack(alignment: .topTrailing) {
                    selectionButton
                    closeButton
                        .padding(showPreviews ? 3 : 0)
                }
            }
        }
        .buttonStyle(.plain)
        .background {
            if compact {
                if isSelected { Capsule().fill(.thickMaterial) }
            } else {
                RoundedRectangle(cornerRadius: 12).fill(.regularMaterial)
                    .overlay { if isSelected { RoundedRectangle(cornerRadius: 12).fill(XenonTheme.selected) } }
            }
        }
        .contextMenu {
            if supportsSplit {
                Button("Open in Split View", systemImage: "rectangle.split.2x1") {
                    browser.openInSplitView(tab)
                    finishSplit()
                }
            }
            Button("Close Tab", systemImage: "xmark") { browser.close(tab) }
        }
    }

    private var selectionButton: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 0) {
                if !compact && showPreviews {
                    Color(uiColor: .secondarySystemBackground)
                        .aspectRatio(1.55, contentMode: .fit)
                        .overlay { preview }
                        .clipped()
                }
                HStack(spacing: 8) {
                    favicon.frame(width: 18, height: 18).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .lineLimit(1)
                        if !compact, let host = tab.url?.host() {
                            Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if !compact { Spacer(minLength: 0) }
                }
                .frame(maxWidth: .infinity)
                .padding(.leading, compact ? 4 : 10)
                .padding(.trailing, !compact && !showPreviews ? 44 : 10)
                .frame(minHeight: compact ? 36 : 48)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(tab.isPrivate ? "Private tab, " + title : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(title)
    }

    @ViewBuilder private var preview: some View {
        if settings {
            Image(systemName: "gearshape").font(.largeTitle).foregroundStyle(.secondary)
        } else if tab.url == nil {
            Image("CoastRange").resizable().scaledToFill()
        } else if let image = tab.pagePreview {
            Image(uiImage: image).resizable().scaledToFill()
                .accessibilityIdentifier("browser.pagePreview")
        } else {
            Image(systemName: "globe").font(.largeTitle).foregroundStyle(.secondary)
        }
    }

    private var closeButton: some View {
        let closeTitle = (tab.isPrivate ? "Close private tab, " : "Close ") + title
        return Button {
            browser.close(tab)
        } label: {
            Image(systemName: "xmark")
                .font(.caption.weight(.semibold))
                .frame(width: compact ? 36 : 28, height: compact ? 36 : 28)
                .background { if !compact { Circle().fill(.regularMaterial) } }
                .frame(width: compact ? 36 : 44, height: compact ? 36 : 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(closeTitle)
        .help(closeTitle)
    }

    @ViewBuilder private var favicon: some View {
        if settings || tab.isPrivate {
            Image(systemName: settings ? "gearshape" : "hand.raised").foregroundStyle(.secondary)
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
