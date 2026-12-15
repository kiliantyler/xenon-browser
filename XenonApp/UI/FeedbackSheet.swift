import FeedbackIntakeClient
import PhotosUI
import SwiftUI
import UIKit
import XenonCore

/// The toolbar starts with a choice. Direct links open the same composer in their known mode.
struct FeedbackModalView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.browserAnimation) private var motion
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserTheme) private var theme
    @ScaledMetric private var choiceHeight: CGFloat = 218
    let store: XenonFeedbackStore
    let tab: BrowserTab?
    let initialMode: XenonFeedbackMode?
    let snapshotProvider: (BrowserTab?) -> XenonDiagnosticsSnapshot
    @State private var mode: XenonFeedbackMode?
    @State private var capturedPageSnapshot: UIImage?

    var body: some View {
        NavigationStack {
            Group {
                if let mode {
                    let page = mode == .pageProblem && store.draft.pageContext?.isStartPage != true ? tab : nil
                    FeedbackComposerView(
                        store: store,
                        tab: page,
                        capturedPageSnapshot: capturedPageSnapshot,
                        snapshotProvider: { snapshotProvider(page) },
                        onDone: { dismiss() }
                    )
                } else if initialMode == nil {
                    topics
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    BrowserControl(title: "Close", symbol: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents(mode == nil && initialMode == nil ? [.height(choiceHeight)] : [.large])
        .onAppear {
            if let initialMode, mode == nil { open(initialMode) }
        }
    }

    private var topics: some View {
        Form {
            Section {
                if let tab {
                    let symbol = tab.url == nil ? XenonFeedbackArea.startPageAndLibrary.symbol : ToolbarButton.siteSettings.symbol
                    theme.feedbackOption("This Page", symbol: symbol) {
                        withAnimation(motion) { open(.pageProblem) }
                    }
                }
                theme.feedbackOption("Xenon in General", symbol: ToolbarButton.feedback.symbol) {
                    withAnimation(motion) { open(.general) }
                }
            }
        }
        .settingsPage("What’s your feedback about?")
    }

    private func open(_ choice: XenonFeedbackMode) {
        let page = choice == .pageProblem ? tab : nil
        if let page, browser.isLocked(page) || !browser.tabs.contains(where: { $0 === page }) {
            dismiss()
            return
        }
        // Choosing a topic is the first point at which the saved draft may change.
        let context = page.map { XenonPageContext(url: $0.url, isPrivate: $0.isPrivate) }
        if let page, !page.isPrivate, page.url != nil { capturedPageSnapshot = page.cachedPreview }
        store.open(mode: choice, pageContext: context)
        mode = choice
    }
}

/// Native iOS `Form` feedback composer for both Page Problem and General Feedback modes.
struct FeedbackComposerView: View {
    @Environment(\.browserAnimation) private var motion
    @Environment(\.browserTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let store: XenonFeedbackStore
    let tab: BrowserTab?
    var capturedPageSnapshot: UIImage?
    let snapshotProvider: () -> XenonDiagnosticsSnapshot
    var onDone: (() -> Void)?

    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var isAttachingPageShot = false
    @State private var showsDiagnostics = false
    @State private var thumbnails: [UUID: UIImage] = [:]

    private var draft: XenonFeedbackDraft { store.draft }
    private var title: String { isPageMode ? "Report a Problem" : ToolbarButton.feedback.title }
    private var isPageMode: Bool { draft.mode == .pageProblem }
    private var isPrivateTab: Bool { draft.pageContext?.isPrivate == true || tab?.isPrivate == true }
    private var remainingImageSlots: Int { max(0, XenonFeedbackDraft.maxImages - draft.images.count) }
    private var pageShotAttached: Bool {
        draft.images.contains { $0.contentType == FeedbackImageFormat.png.rawValue }
    }
    private var pagePreviewThumbnail: UIImage? {
        guard !isPrivateTab, let capturedPageSnapshot else { return nil }
        return capturedPageSnapshot
    }
    private var canAttachCurrentPage: Bool {
        isPageMode && !isPrivateTab && (capturedPageSnapshot != nil || tab?.url != nil)
            && !pageShotAttached && store.isEditable && remainingImageSlots > 0 && !isAttachingPageShot
    }

    private var selectedProblemsSummary: String {
        draft.problems.isEmpty ? "Choose" : draft.problems.map(\.label).joined(separator: ", ")
    }

    private var selectedAreasSummary: String {
        draft.areas.isEmpty ? "Optional" : draft.areas.map(\.label).joined(separator: ", ")
    }

    var body: some View {
        Group {
            if let confirmation = store.confirmation {
                confirmationView(confirmation)
            } else {
                composerForm
            }
        }
        .animation(motion, value: store.confirmation != nil)
        .animation(motion, value: draft.images.map(\.id))
        .settingsPage(title)
        .toolbar {
            ToolbarItem(placement: .principal) {
                ViewThatFits(in: .horizontal) {
                    Text(title).fixedSize()
                    Text(isPageMode ? "Report" : "Feedback")
                }
                .font(.headline)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
            }
            if store.confirmation == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.isLocked ? "Retry" : "Send") {
                        Task { await store.send(snapshot: snapshotProvider()) }
                    }
                    .fontWeight(.semibold)
                    .disabled(!store.canSend)
                    .accessibilityIdentifier("feedback.sendButton")
                }
            }
        }
        .onChange(of: pickedPhotos) { _, items in
            guard !items.isEmpty else { return }
            let batch = Array(items.prefix(remainingImageSlots))
            pickedPhotos = []
            Task {
                for item in batch {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await store.addImage(data, format: .jpeg)
                    }
                }
            }
        }
        .task(id: draft.images) {
            let paths = draft.images.map { ($0.id, store.imageURL(for: $0).path) }
            thumbnails = await Task.detached(priority: .userInitiated) {
                Dictionary(uniqueKeysWithValues: paths.compactMap { id, path in
                    UIImage(contentsOfFile: path)?
                        .preparingThumbnail(of: CGSize(width: 160, height: 160))
                        .map { (id, $0) }
                })
            }.value
        }
    }

    private var composerForm: some View {
        Form {
            if let error = store.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.subheadline)
                }
            }

            if isPageMode {
                pageSection
                pageDetailsSection
            } else {
                generalDetailsSection
            }

            screenshotsSection
            diagnosticsSection

            if !store.isAvailable {
                Section {
                    if let fallbackURL = store.githubFallbackURL(
                        diagnostics: store.diagnosticsPreview(snapshot: snapshotProvider())
                    ) {
                        Link(destination: fallbackURL) {
                            Label("Open on GitHub Issues", systemImage: "arrow.up.right.square")
                        }
                    }
                } footer: {
                    Text("Direct in-app delivery is not configured in this build yet; opening on GitHub pre-fills your report using your chosen site-sharing setting.")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var pageSection: some View {
        Section {
            if draft.pageContext?.isStartPage == true {
                Label("Start Page", systemImage: XenonFeedbackArea.startPageAndLibrary.symbol)
            } else if isPrivateTab {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Private Tab")
                        Text("Private tab: site address and page screenshot are omitted.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(.secondary)
                }
            } else if let context = draft.pageContext, let host = context.host {
                HStack(spacing: 12) {
                    IconTile(
                        url: tab?.faviconURL ?? IconTile.siteIcon(host: host),
                        site: host,
                        initial: String(host.prefix(1)).uppercased(),
                        size: 32
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.sharedSiteValue(for: draft.siteSharing) ?? "Site omitted")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(draft.siteSharing == .omit ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(draft.siteSharing == .fullURL ? "Full address will be shared"
                             : draft.siteSharing == .domainOnly ? "Only the domain will be shared"
                             : "No website address will be shared")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("Share Site", selection: Binding(
                    get: { draft.siteSharing },
                    set: { mode in store.edit { $0.siteSharing = mode } }
                )) {
                    ForEach(XenonSiteSharingMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .disabled(!store.isEditable)
            }
        }
    }

    private var pageDetailsSection: some View {
        Section {
            NavigationLink {
                categories
            } label: {
                LabeledContent("What went wrong?") {
                    Text(selectedProblemsSummary)
                        .foregroundStyle(draft.problems.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .disabled(!store.isEditable)

            TextField(
                draft.picks(.other) ? "Describe what went wrong" : "Notes (optional)",
                text: Binding(
                    get: { draft.notes },
                    set: { value in store.edit { $0.notes = value } }
                ),
                axis: .vertical
            )
            .lineLimit(4...10)
            .disabled(!store.isEditable)
        } footer: {
            if let validation = draft.validationError {
                Text(validation).foregroundStyle(.red)
            }
        }
    }

    private var generalDetailsSection: some View {
        Section {
            Picker("Kind", selection: Binding(
                get: { draft.kind },
                set: { kind in store.edit { $0.kind = kind } }
            )) {
                ForEach(FeedbackKind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            .disabled(!store.isEditable)

            NavigationLink {
                categories
            } label: {
                LabeledContent("Area") {
                    Text(selectedAreasSummary)
                        .foregroundStyle(draft.areas.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .disabled(!store.isEditable)

            TextField("Title (optional)", text: Binding(
                get: { draft.title },
                set: { value in store.edit { $0.title = value } }
            ))
            .disabled(!store.isEditable)

            TextField(
                "Details",
                text: Binding(
                    get: { draft.notes },
                    set: { value in store.edit { $0.notes = value } }
                ),
                axis: .vertical
            )
            .lineLimit(4...10)
            .disabled(!store.isEditable)
        } footer: {
            if let validation = draft.validationError {
                Text(validation).foregroundStyle(.red)
            }
        }
    }

    private var screenshotsSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(draft.images) { image in
                        attachedThumbnailTile(image)
                    }

                    if canAttachCurrentPage {
                        Button {
                            attachCurrentPage()
                        } label: {
                            ZStack {
                                if let preview = pagePreviewThumbnail {
                                    Image(uiImage: preview)
                                        .resizable()
                                        .scaledToFill()
                                        .opacity(0.45)
                                } else {
                                    theme.tint.opacity(0.12)
                                }
                                VStack(spacing: 4) {
                                    if isAttachingPageShot {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "camera.viewfinder")
                                            .font(.title3)
                                    }
                                    Text("This Page")
                                        .font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(.primary)
                                .padding(6)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                            }
                            .frame(width: 80, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(theme.tint.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Attach Current Page Screenshot")
                    }

                    if store.isEditable && remainingImageSlots > 0 {
                        PhotosPicker(
                            selection: $pickedPhotos,
                            maxSelectionCount: remainingImageSlots,
                            matching: .images
                        ) {
                            VStack(spacing: 6) {
                                Image(systemName: "photo.badge.plus")
                                    .font(.title3)
                                Text("Add Photo")
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(.tint)
                            .frame(width: 80, height: 80)
                            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .accessibilityLabel("Choose Photo")
                    }
                }
                .padding(.vertical, 4)
            }

            if let imageError = store.imageError {
                Text(imageError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Screenshots (\(draft.images.count)/\(XenonFeedbackDraft.maxImages))")
        } footer: {
            Text("EXIF, GPS, and camera metadata are removed on your device before upload.")
        }
    }

    private func attachCurrentPage() {
        isAttachingPageShot = true
        Task {
            let data: Data?
            if let capturedPageSnapshot {
                data = await Task.detached { capturedPageSnapshot.pngData() }.value
            } else if let tab {
                data = await tab.captureFeedbackSnapshot()
            } else {
                data = nil
            }
            if let data {
                await store.addImage(data, format: .png)
            }
            isAttachingPageShot = false
        }
    }

    private func attachedThumbnailTile(_ image: PreparedFeedbackImage) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let uiImage = thumbnails[image.id] ?? UIImage(contentsOfFile: store.imageURL(for: image).path) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.secondary.opacity(0.2)
                        .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                }
            }
            .frame(width: 80, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            if store.isEditable {
                Button {
                    store.removeImage(image.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.75))
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove screenshot")
                .offset(x: 6, y: -6)
            }
        }
        .padding(.top, 6)
        .padding(.trailing, 6)
    }

    private var diagnosticsSection: some View {
        Section {
            Toggle("Include Browser Diagnostics", isOn: Binding(
                get: { draft.includeDiagnostics },
                set: { on in store.edit { $0.includeDiagnostics = on } }
            ))
            .disabled(!store.isEditable)

            if draft.includeDiagnostics {
                DisclosureGroup("Preview Diagnostics", isExpanded: $showsDiagnostics) {
                    let preview = store.diagnosticsPreview(snapshot: snapshotProvider()) ?? ""
                    Text(preview)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } footer: {
            let metricCount = store.metricKitReportCount
            Text(metricCount > 0
                 ? "Includes app/OS version, Shields, layout settings, and \(metricCount) allowlisted crash or hang stack summaries. Never includes history, cookies, open tabs, or Kagi tokens."
                 : "Includes app/OS version, Shields, and layout settings. Never includes history, cookies, open tabs, or Kagi tokens.")
        }
    }

    private func confirmationView(_ confirmation: FeedbackConfirmation) -> some View {
        ContentUnavailableView {
            Label("Feedback Sent", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } description: {
            VStack(spacing: 8) {
                Text("Reference \(confirmation.reference)")
                    .font(.headline.monospaced())
                    .textSelection(.enabled)
                if confirmation.droppedAttachments > 0 {
                    let count = confirmation.droppedAttachments
                    Text("Your report was received, though \(count) \(count == 1 ? "image" : "images") could not be attached.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } actions: {
            Button("Done") {
                store.dismissConfirmation()
                if let onDone {
                    onDone()
                } else {
                    dismiss()
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var categories: some View {
        Form {
            if isPageMode {
                ForEach(XenonPageProblem.allCases) { problem in
                    theme.feedbackOption(problem.label, symbol: problem.symbol, selected: draft.picks(problem), motion: motion) {
                        store.edit { $0.toggle(problem) }
                    }
                }
            } else {
                ForEach(XenonFeedbackArea.allCases) { area in
                    theme.feedbackOption(area.label, symbol: area.symbol, selected: draft.picks(area), motion: motion) {
                        store.edit { $0.toggle(area) }
                    }
                }
            }
        }
        .settingsPage(isPageMode ? "What went wrong?" : "Area")
    }
}

private extension XenonTheme {
    @MainActor func feedbackOption(_ title: String, symbol: String, selected: Bool? = nil,
                        motion: Animation? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label { Text(title).foregroundStyle(ink) } icon: {
                    if selected == nil {
                        Image(systemName: symbol).foregroundStyle(tint)
                    } else {
                        XenonTheme.glyph(symbol, color: secondary, styled: true)
                    }
                }
                Spacer()
                if selected == true {
                    Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(motion, value: selected)
        .accessibilityAddTraits(selected == true ? .isSelected : [])
    }
}
