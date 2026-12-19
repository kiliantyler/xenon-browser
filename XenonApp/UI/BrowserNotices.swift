import SwiftUI

/// Transient feedback belongs to the pane that owns its controls and palette.
/// Page actions stay local to their tab. Window actions appear only once in a split.
struct BrowserNotices: View {
    @Environment(\.noticeMotion) private var noticeMotion
    @Environment(\.noticeEdge) private var edge
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.showSheet) private var showSheet
    @ObservedObject var tab: BrowserTab
    @ObservedObject var downloads: DownloadStore
    @GestureState(resetTransaction: Transaction(animation: .spring(.browser))) private var swipe: CGFloat = 0

    var body: some View {
        let primary = browser.selectedTabID == tab.id
        let undo = primary ? browser.undoTabs.first?.id : nil
        VStack(spacing: 0) {
            if primary, browser.notice != nil {
                LibraryNotice()
            } else {
                pageNotice
                if primary {
                    downloadNotice
                    if !tab.isPrivate { UndoCloseButton() }
                }
            }
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 8)
        .animation(noticeMotion, value: browser.notice?.id)
        .animation(noticeMotion, value: tab.readerUnavailable)
        .animation(noticeMotion, value: tab.blockedPopUps.count)
        .animation(noticeMotion, value: tab.blockedPopUps.noticeID)
        .animation(noticeMotion, value: tab.translation)
        .animation(noticeMotion, value: downloads.completed)
        .animation(noticeMotion, value: downloads.transfers.last?.id)
        .noticeExpiry(undo) {
            if browser.undoTabs.first?.id == undo { browser.dismissUndo() }
        }
    }

    @ViewBuilder private var pageNotice: some View {
        if let id = tab.blockedPopUps.noticeID {
            let count = tab.blockedPopUps.count
            NoticePill(symbol: "rectangle.on.rectangle", trigger: id) {
                Text(count == 1 ? "Pop-up blocked" : "\(count.formatted()) pop-ups blocked")
                    .contentTransition(.numericText())
                BrowserControl(title: count == 1 ? "Open" : "Show blocked pop-ups",
                               symbol: count == 1 ? "arrow.up.forward.square" : "list.bullet", feedback: .actionOwned) {
                    Task {
                        if await tab.openPopUp(id, fromNotice: true) { browser.haptics.play(.open) }
                    }
                }
                BrowserControl(dismissing: "Dismiss pop-up") { tab.dismissPopUp(id) }
            }
            .offset(x: noticeMotion == nil ? 0 : swipe)
            .gesture(DragGesture(minimumDistance: 12)
                .updating($swipe) { value, offset, _ in offset = value.translation.width }
                .onEnded { value in
                    let drag = value.translation
                    guard abs(drag.width) > abs(drag.height),
                          abs(value.predictedEndTranslation.width) > 80,
                          tab.dismissPopUp(id) else { return }
                    browser.haptics.play(.swipeOrBulkClose)
                })
            .transition(noticeMotion == nil ? .identity : .asymmetric(
                insertion: .notice(from: edge),
                removal: swipe == 0 ? .notice(from: edge) : .move(edge: swipe < 0 ? .leading : .trailing).combined(with: .opacity)
            ))
            .id(id)
            .noticeExpiry(id) { tab.dismissPopUp(id) }
        } else if tab.readerUnavailable {
            NoticePill(symbol: "doc.plaintext") {
                Text("Reader isn’t available for this page.")
                BrowserControl(dismissing: "Dismiss Reader notice") { tab.readerUnavailable = false }
            }
        } else {
            switch tab.translation {
            case .translating:
                NoticePill(symbol: nil) {
                    Text("Translating page")
                    BrowserControl(dismissing: "Cancel Translation", action: tab.toggleTranslation)
                }
            case .translated(_, showsNotice: true):
                NoticePill(symbol: "checkmark") {
                    Text("Page translated")
                    BrowserControl(title: "Show Original", symbol: "arrow.uturn.backward", action: tab.toggleTranslation)
                    BrowserControl(dismissing: "Dismiss Translation notice", action: tab.dismissTranslationNotice)
                }
            case .failed:
                NoticePill(symbol: "exclamationmark") {
                    Text("Couldn’t translate page")
                    BrowserControl(title: "Retry Translation", symbol: "arrow.clockwise", feedback: .silent, action: tab.toggleTranslation)
                    BrowserControl(dismissing: "Dismiss Translation notice", action: tab.dismissTranslationNotice)
                }
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder private var downloadNotice: some View {
        if let completed = downloads.completed {
            NoticePill(symbol: "checkmark", badgeAction: ("Show Downloads", {
                guard downloads.completed == completed else { return }
                downloads.completed = nil
                showSheet(.downloads, tab)
            })) {
                Text(completed.lastPathComponent).lineLimit(1).truncationMode(.middle)
                BrowserControl(dismissing: "Dismiss") {
                    if downloads.completed == completed { downloads.completed = nil }
                }
            }
            .noticeExpiry(completed) {
                if downloads.completed == completed { downloads.completed = nil }
            }
        } else if let item = downloads.transfers.last {
            NoticePill(symbol: "arrow.down", badgeAction: ("Show Downloads", { showSheet(.downloads, tab) })) {
                TransferRow(downloads: downloads, item: item)
            }
        }
    }
}

/// A save or removal can be undone over a page or inside the library.
struct LibraryNotice: View {
    @Environment(\.noticeMotion) private var noticeMotion
    @EnvironmentObject private var browser: BrowserStore

    var body: some View {
        ZStack {
            if let notice = browser.notice {
                NoticePill(symbol: notice.section.symbol, trigger: notice.id) {
                    Text(notice.message)
                    BrowserControl(title: notice.action, symbol: "arrow.uturn.backward", feedback: .actionOwned) {
                        guard browser.notice?.id == notice.id else { return }
                        browser.notice = nil
                        notice.perform(browser)
                    }
                    BrowserControl(dismissing: "Dismiss") {
                        if browser.notice?.id == notice.id { browser.notice = nil }
                    }
                }
                .id(notice.id)
                .noticeExpiry(notice.id) {
                    if browser.notice?.id == notice.id { browser.notice = nil }
                }
            }
        }
        .animation(noticeMotion, value: browser.notice?.id)
    }
}

private extension View {
    func noticeExpiry<ID: Equatable>(_ id: ID?, dismiss: @escaping @MainActor () -> Void) -> some View {
        task(id: id) {
            guard id != nil else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }
}

extension EnvironmentValues {
    /// Only notices in a page pane emerge from its address. Library sheets and Tabs keep their own transition.
    @Entry var noticeEdge: VerticalEdge?

    fileprivate var noticeMotion: Animation? {
        if noticeEdge != nil { return browserAnimation }
        return browserAnimation == nil ? nil : .spring(duration: 0.34, bounce: 0.14)
    }
}

private extension AnyTransition {
    @MainActor static func notice(from edge: VerticalEdge?) -> AnyTransition {
        guard let edge else { return XenonTheme.rise }
        return .offset(y: edge == .top ? -32 : 32).combined(with: .opacity)
    }
}

/// The same glass, accent, type and transition for every notice, including Undo Close in Tabs.
private struct NoticePill<Content: View>: View {
    @Environment(\.browserTheme) private var theme
    @Environment(\.browserAnimation) private var motion
    @Environment(\.noticeEdge) private var edge
    let symbol: String?
    var trigger: UUID?
    var badgeAction: (title: String, perform: () -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        let compact = edge != nil
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous).inset(by: compact ? 4 : 0)
        HStack(spacing: compact ? 0 : 4) {
            if let badgeAction {
                Button(action: badgeAction.perform) {
                    badge.frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(badgeAction.title)
                .help(badgeAction.title)
            } else {
                badge.padding(.leading, compact ? 12 : 5).padding(.trailing, compact ? 7 : 5)
                    .accessibilityHidden(true)
            }
            content()
        }
        .font(compact ? .footnote.weight(.medium) : .subheadline.weight(.semibold))
        .foregroundStyle(theme.ink)
        .padding(.trailing, 4)
        .frame(minHeight: 44)
        .background(theme.panel.opacity(0.84), in: shape)
        .floatingBrowserControl(in: shape)
        .overlay(shape.strokeBorder(.white.opacity(0.28), lineWidth: 0.75).allowsHitTesting(false))
        .shadow(color: theme.secondary.opacity(compact ? 0.08 : 0.18), radius: compact ? 3 : 9, y: compact ? 1 : 4)
        .contentShape(Capsule())
        .geometryGroup()
        .transition(motion == nil ? .identity : .notice(from: edge))
    }

    private var badge: some View {
        ZStack {
            if edge == nil {
                Circle().fill(theme.badgeGradient(isPrivate: false)).frame(width: 34, height: 34)
            }
            if let symbol {
                Image(systemName: symbol)
                    .font(edge == nil ? .system(size: 16, weight: .bold) : .footnote.weight(.semibold))
                    .foregroundStyle(edge == nil ? Color.white : theme.tint)
                    .symbolEffect(.bounce, value: motion == nil || edge != nil ? nil : trigger)
            } else {
                ProgressView().tint(edge == nil ? .white : theme.tint)
            }
        }
        .frame(minWidth: edge == nil ? 34 : 18, minHeight: edge == nil ? 34 : 18)
    }
}

struct UndoCloseButton: View {
    @Environment(\.noticeMotion) private var noticeMotion
    @Environment(\.noticeEdge) private var edge
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    var includeRecent = false
    /// The overview must capture the source and freeze its cards before restoring the tab.
    var perform: ((() -> Void) -> Void)?

    var body: some View {
        let count = browser.undoTabs.count
        let last = includeRecent && count == 0 ? browser.recentlyClosed.first : nil
        let title = last != nil ? "Reopen last closed tab" : count == 1 ? "Undo close tab" : "Undo close \(count) tabs"
        let trigger = browser.undoTabs.first?.id ?? last?.id
        ZStack {
            if trigger != nil {
                Button {
                    let restore = {
                        if let last { browser.reopen(last) } else { browser.undoClose() }
                    }
                    if let perform { perform(restore) } else { withAnimation(motion) { restore() } }
                } label: {
                    NoticePill(symbol: "arrow.uturn.backward", trigger: trigger) {
                        Text(last != nil ? "Reopen Tab" : count > 1 ? "Undo Close \(count) Tabs" : "Undo Close")
                            .contentTransition(.numericText())
                            .padding(.trailing, 12)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .help(title)
                .transition(motion == nil ? .identity : .notice(from: edge))
            }
        }
        .animation(noticeMotion, value: trigger)
    }
}
