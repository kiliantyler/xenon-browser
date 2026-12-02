import SwiftUI
import XenonCore

struct BrowserRootView: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    @State private var sheet: BrowserSheet?
    @State private var isShowingSettings = false
    @State private var showsSidebar = false

    @AppStorage("browser.controls.relocated") private var controlsRelocated = false

    private let sidebarWidth: CGFloat = 222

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
            let canPin = proxy.size.width >= 800 && layout.companion == nil
            ZStack(alignment: .topLeading) {
                if let tab = browser.selectedTab {
                    HStack(spacing: 0) {
                        if canPin {
                            Color.clear
                                .frame(width: showsSidebar ? sidebarWidth : 0)
                                .overlay(alignment: .trailing) {
                                    if showsSidebar {
                                        tabList(canSplit: layout.supportsSplit)
                                            .frame(width: sidebarWidth)
                                            .transition(.opacity)
                                    }
                                }
                                .clipped()
                        }
                        primaryPane(tab, layout: layout, canPin: canPin)
                    }
                    .frame(width: layout.primary.width, height: layout.primary.height)
                    .position(x: layout.primary.midX, y: layout.primary.midY)
                    if let frame = layout.companion {
                        Group {
                            if let splitTab {
                                BrowserPage(tab: splitTab, sheet: $sheet, controlsEdge: controlsEdge(normallyAtBottom: false)) {
                                    HStack(spacing: 6) {
                                        AddressField(tab: splitTab).id(splitTab.id)
                                        BrowserControl(title: "Close split view", symbol: "xmark") {
                                            browser.splitTabID = nil
                                        }
                                        .floatingBrowserControl()
                                    }
                                    .padding(8)
                                }
                            } else {
                                tabList(canSplit: true)
                            }
                        }
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                        .transition(.opacity)
                    }
                } else {
                    ProgressView().task { browser.newTab() }
                }
            }
            .animation(motion, value: showsSidebar)
            .animation(motion, value: splitTab != nil)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .sheet(item: $sheet) { destination in
                switch destination {
                case .tabs:
                    tabList(canSplit: layout.supportsSplit, presented: true)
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
        .toolbar(isShowingSettings ? .visible : .hidden, for: .navigationBar)
    }

    private func division(in proxy: GeometryProxy) -> CGRect? {
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .division, layoutDirectionBehavior: .fixed).first?.frame
        }
        return nil
    }

    private func primaryPane(_ tab: BrowserTab, layout: BrowserLayout, canPin: Bool) -> some View {
        let width = layout.primary.width - (canPin && showsSidebar ? sidebarWidth : 0)
        let compact = width < 550
        let edge = controlsEdge(normallyAtBottom: compact)
        return BrowserPage(tab: tab, sheet: $sheet, controlsEdge: edge,
                           showsSettings: isShowingSettings) {
            BrowserChrome(tab: tab, isShowingSettings: $isShowingSettings, sheet: $sheet,
                          compact: compact, supportsSplit: layout.supportsSplit, controlsEdge: edge,
                          relocated: $controlsRelocated, showTabs: {
                if canPin {
                    showsSidebar.toggle()
                } else {
                    sheet = .tabs
                }
            }, sidebarVisible: canPin && showsSidebar)
        }
    }

    private func controlsEdge(normallyAtBottom: Bool) -> VerticalEdge {
        normallyAtBottom != controlsRelocated ? .bottom : .top
    }

    private func tabList(canSplit: Bool, presented: Bool = false) -> some View {
        TabStrip(isShowingSettings: $isShowingSettings, supportsSplit: canSplit, onSelect: {
            if presented { sheet = nil }
        }, onClose: presented ? { sheet = nil } : nil)
    }
}

private struct BrowserPage<Controls: View>: View {
    @ObservedObject var tab: BrowserTab
    @Binding var sheet: BrowserSheet?
    let controlsEdge: VerticalEdge
    var showsSettings = false
    @ViewBuilder let controls: () -> Controls
    @State private var controlsHeight: CGFloat = 60

    var body: some View {
        pageContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: controlsEdge == .top ? .top : .bottom) {
                controls()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
            }
    }

    private var pageContent: some View {
        ZStack {
            if showsSettings {
                SettingsView()
                    .safeAreaInset(edge: controlsEdge, spacing: 0) { Color.clear.frame(height: controlsHeight) }
            } else if tab.url == nil {
                NewTabView(tab: tab, sheet: $sheet, controlsEdge: controlsEdge, controlsHeight: controlsHeight)
            } else {
                BrowserWebView(tab: tab, controlsEdge: controlsEdge, controlsHeight: controlsHeight)
                    .id(tab.id)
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
