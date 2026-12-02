import SwiftUI

struct TabStrip: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    @Binding var isShowingSettings: Bool
    let supportsSplit: Bool
    let onSelect: () -> Void
    var onClose: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tabs").font(.title2.bold())
                Spacer()
                BrowserControl(title: "New tab", symbol: "plus") {
                    browser.newTab()
                    finishSelection()
                }
                if let onClose {
                    BrowserControl(title: "Close tabs", symbol: "xmark", action: onClose)
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 6)
            .padding(.top, 12)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(browser.tabs) { tab in
                            VerticalTabRow(tab: tab, supportsSplit: supportsSplit,
                                           settings: isShowingSettings && browser.selectedTabID == tab.id,
                                           finishSplit: finishSelection) {
                                browser.select(tab)
                                finishSelection()
                            }
                            .id(tab.id)
                        }
                    }
                    .animation(motion, value: browser.tabs.count)
                    .animation(motion, value: browser.selectedTabID)
                    .padding(8)
                }
                .onChange(of: browser.selectedTabID, initial: true) { previous, id in
                    guard let id else { return }
                    withAnimation(previous == id ? nil : motion) {
                        reader.scrollTo(id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Vertical tabs")
    }

    private func finishSelection() {
        isShowingSettings = false
        onSelect()
    }
}

private struct VerticalTabRow: View {
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    let supportsSplit: Bool
    let settings: Bool
    let finishSplit: () -> Void
    let select: () -> Void

    private var title: String { settings ? "Settings" : tab.title }
    private var isSelected: Bool { tab.id == browser.selectedTabID }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: select) {
                HStack(spacing: 10) {
                    favicon.frame(width: 20, height: 20)
                    Text(title)
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .help(title)
            BrowserControl(title: "Close \(title)", symbol: "xmark", action: { browser.close(tab) })
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .background(isSelected ? XenonTheme.selected : .clear, in: RoundedRectangle(cornerRadius: 12))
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
