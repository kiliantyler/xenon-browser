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
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 5) { tabItems }
                            .padding(.horizontal, 8)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: 40)
                    .accessibilityLabel("Tab bar")
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Tabs").font(.title2.bold())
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
                        .padding(.top, 14)
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 148))], spacing: 12) { tabItems }
                                .padding(.horizontal)
                        }
                    }
                    .background(XenonTheme.window)
                }
            }
            .onChange(of: browser.selectedTabID, initial: true) { previous, id in
                guard let id else { return }
                withAnimation(previous == id ? nil : motion) { reader.scrollTo(id) }
            }
        }
    }

    private var tabItems: some View {
        ForEach(browser.tabs) { tab in
            TabItem(tab: tab, compact: horizontal, supportsSplit: supportsSplit,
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
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    let compact: Bool
    let supportsSplit: Bool
    let settings: Bool
    let finishSplit: () -> Void
    let select: () -> Void

    private var title: String { settings ? "Settings" : tab.title }
    private var isSelected: Bool { tab.id == browser.selectedTabID }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: select) {
                let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                layout {
                    favicon.frame(width: 20, height: 20).accessibilityHidden(true)
                    Text(title)
                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                        .lineLimit(compact ? 1 : 2)
                    if !compact, let host = tab.url?.host() {
                        Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, 10)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(tab.isPrivate ? "Private tab, " + title : title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .help(title)
            if !compact || isSelected {
                let closeTitle = (tab.isPrivate ? "Close private tab, " : "Close ") + title
                Button {
                    browser.close(tab)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .frame(width: compact ? 36 : 44, height: compact ? 36 : 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(closeTitle)
                .help(closeTitle)
            }
        }
        .frame(width: compact ? 156 : nil, height: compact ? 36 : 96)
        .buttonStyle(.plain)
        .background(isSelected ? XenonTheme.selected : .clear, in: RoundedRectangle(cornerRadius: 12))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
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
