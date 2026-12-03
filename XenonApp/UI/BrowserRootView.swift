import SwiftUI
import XenonCore

struct BrowserRootView: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.hasVerticalBrowserBar) private var railAvailable
    @Environment(\.browserAnimation) private var motion
    @State private var sheet: BrowserSheet?
    @State private var isShowingSettings = false

    @AppStorage("browser.controls.relocated") private var controlsRelocated = false

    var body: some View {
        if #available(iOS 27.1, *) {
            workspace.toolbarVerticalBehavior(controlsRelocated ? .disabled : .automatic)
        } else {
            workspace
        }
    }

    private var workspace: some View {
        GeometryReader { proxy in
            let splitTab = browser.splitTab
            let layout = BrowserLayout(size: proxy.size, division: division(in: proxy), split: splitTab != nil)
            // A single website can span the fold. Keep its interactive chrome in
            // one usable region, and divide the website only for an explicit split.
            let primaryFrame = splitTab == nil ? CGRect(origin: .zero, size: proxy.size) : layout.primary
            ZStack(alignment: .topLeading) {
                if let tab = browser.selectedTab {
                    primaryPane(tab, layout: layout, bleed: verticalBleed(for: primaryFrame, in: proxy))
                        .frame(width: primaryFrame.width, height: primaryFrame.height)
                        .position(x: primaryFrame.midX, y: primaryFrame.midY)
                    if let frame = layout.companion, let splitTab {
                        BrowserPage(tab: splitTab, sheet: $sheet, controlsEdge: controlsEdge(normallyAtBottom: false),
                                    bleed: verticalBleed(for: frame, in: proxy), controlsSize: frame.size,
                                    relocated: controlsRelocated) {
                            HStack(spacing: 6) {
                                AddressField(tab: splitTab).id(splitTab.id)
                                if !splitTab.isReading {
                                    BrowserControl(title: "Close split view", symbol: "xmark") {
                                        browser.splitTabID = nil
                                    }
                                    .floatingBrowserControl()
                                }
                            }
                            .padding(8)
                        }
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                        .transition(.opacity)
                    }
                } else {
                    ProgressView().task { browser.newTab() }
                }
            }
            .animation(motion, value: splitTab != nil)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .sheet(item: $sheet) { destination in
                switch destination {
                case .tabs:
                    TabStrip(isShowingSettings: $isShowingSettings, supportsSplit: layout.supportsSplit,
                             onSelect: { sheet = nil }, onClose: { sheet = nil })
                        .presentationDragIndicator(.visible)
                case .shields:
                    if let tab = browser.selectedTab {
                        ShieldsPanel(tab: tab)
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.visible)
                    }
                case .bookmarks, .history:
                    LibraryView(selection: destination) { isShowingSettings = false }
                case .extensions, .profile:
                    NavigationStack {
                        List {
                            if destination == .extensions {
                                Label("Xenon Shields", systemImage: "shield.lefthalf.filled")
                            } else {
                                Label("Bookmarks and preferences stay on this device.", systemImage: "iphone")
                            }
                        }
                        .navigationTitle(destination == .extensions ? "Extensions" : "On this device")
                        .toolbar {
                            BrowserControl(title: "Close", symbol: "xmark") { sheet = nil }
                        }
                    }
                    .presentationDetents([.medium])
                }
            }
        }
        .background(XenonTheme.window.ignoresSafeArea())
        .toolbar(isShowingSettings || (railAvailable && !controlsRelocated) ? .visible : .hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func division(in proxy: GeometryProxy) -> CGRect? {
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .division, layoutDirectionBehavior: .fixed).first?.frame
        }
        return nil
    }

    private func verticalBleed(for frame: CGRect, in proxy: GeometryProxy) -> EdgeInsets {
        EdgeInsets(top: frame.minY == 0 ? proxy.safeAreaInsets.top : 0, leading: 0,
                   bottom: frame.maxY == proxy.size.height ? proxy.safeAreaInsets.bottom : 0, trailing: 0)
    }

    private func primaryPane(_ tab: BrowserTab, layout: BrowserLayout, bleed: EdgeInsets) -> some View {
        let compact = layout.primary.width < 550
        let edge = controlsEdge(normallyAtBottom: compact)
        return BrowserPage(tab: tab, sheet: $sheet, controlsEdge: edge, bleed: bleed,
                           controlsSize: layout.primary.size, relocated: controlsRelocated,
                           showsSettings: isShowingSettings) {
            BrowserChrome(tab: tab, isShowingSettings: $isShowingSettings, sheet: $sheet,
                          compact: compact, supportsSplit: layout.supportsSplit, controlsEdge: edge,
                          relocated: $controlsRelocated)
        }
    }

    private func controlsEdge(normallyAtBottom: Bool) -> VerticalEdge {
        normallyAtBottom != controlsRelocated ? .bottom : .top
    }
}

private struct BrowserPage<Controls: View>: View {
    @ObservedObject var tab: BrowserTab
    @Binding var sheet: BrowserSheet?
    let controlsEdge: VerticalEdge
    let bleed: EdgeInsets
    let controlsSize: CGSize
    let relocated: Bool
    var showsSettings = false
    @ViewBuilder let controls: () -> Controls
    @State private var controlsHeight: CGFloat = 60

    private var activeEdge: VerticalEdge {
        tab.isReading && !showsSettings ? (relocated ? .top : .bottom) : controlsEdge
    }

    var body: some View {
        pageContent
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .topLeading) {
                controls()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
                    .frame(width: controlsSize.width, height: controlsSize.height,
                           alignment: activeEdge == .top ? .top : .bottom)
            }
    }

    private var pageContent: some View {
        ZStack {
            if showsSettings {
                SettingsView()
                    .safeAreaInset(edge: controlsEdge, spacing: 0) { Color.clear.frame(height: controlsHeight) }
                    .frame(width: controlsSize.width, height: controlsSize.height)
            } else if tab.url == nil {
                NewTabView(tab: tab, sheet: $sheet, controlsEdge: controlsEdge, controlsHeight: controlsHeight)
                    .frame(width: controlsSize.width, height: controlsSize.height)
            } else {
                BrowserWebView(tab: tab, controlsEdge: activeEdge, controlsHeight: controlsHeight, bleed: bleed)
                    .id(tab.id)
                    .padding(.top, -bleed.top)
                    .padding(.bottom, -bleed.bottom)
            }
            if !showsSettings, let error = tab.lastError {
                ContentUnavailableView {
                    Label("Couldn’t Open Page", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    BrowserControl(title: "Try again", symbol: "arrow.clockwise", action: tab.reloadOrStop)
                }
                .background(.background)
            }
        }
        .overlay(alignment: .topLeading) {
            if tab.isLoading {
                ProgressView(value: tab.estimatedProgress)
                    .progressViewStyle(.linear)
                    .accessibilityLabel("Loading page")
            }
        }
    }
}

enum BrowserSheet: String, Identifiable {
    case tabs, shields, bookmarks, history, extensions, profile
    var id: Self { self }
}
