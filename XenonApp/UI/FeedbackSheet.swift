import FeedbackIntakeClient
import PhotosUI
import SwiftUI
import UIKit
import XenonCore

/// Native Xenon feedback composer supporting both Page Problem reports (from Page Menu & Website Settings)
/// and General Feedback (from Settings > About).
struct FeedbackSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: XenonFeedbackStore
    let tab: BrowserTab?
    let snapshotProvider: () -> XenonDiagnosticsSnapshot

    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var isCapturingPage = false
    @State private var showsDiagnostics = false

    private var draft: XenonFeedbackDraft { store.draft }
    private var isPageMode: Bool { draft.mode == .pageProblem }
    private var isPrivateTab: Bool { draft.pageContext?.isPrivate == true || tab?.isPrivate == true }
    private var remainingImageSlots: Int { max(0, XenonFeedbackDraft.maxImages - draft.images.count) }
    private var canCaptureCurrentPage: Bool {
        isPageMode && !isPrivateTab && tab?.url != nil && store.isEditable && remainingImageSlots > 0 && !isCapturingPage
    }

    var body: some View {
        NavigationStack {
            Group {
                if let confirmation = store.confirmation {
                    confirmationView(confirmation)
                } else {
                    composerForm
                }
            }
            .navigationTitle(isPageMode ? "Report a Problem" : "Send Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .statusClusterInCorner()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    BrowserControl(title: "Close", symbol: "xmark") { dismiss() }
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
                dismiss()
            }
            .buttonStyle(.borderedProminent)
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
                pageSiteSection
                pageProblemsSection
            } else {
                generalTypeSection
                generalAreasSection
            }

            detailsSection
            screenshotsSection
            diagnosticsSection

            if !store.isAvailable {
                Section {
                    Text("Feedback delivery is not configured in this build yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var pageSiteSection: some View {
        Section {
            if isPrivateTab {
                Label("Private tab: site address and page screenshot are omitted.", systemImage: "hand.raised.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let context = draft.pageContext, context.host != nil {
                Picker("Share site", selection: Binding(
                    get: { draft.siteSharing },
                    set: { mode in store.edit { $0.siteSharing = mode } }
                )) {
                    ForEach(XenonSiteSharingMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!store.isEditable)

                if let shared = context.sharedSiteValue(for: draft.siteSharing) {
                    Text(shared)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                } else {
                    Text("No site address will be included.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Page")
        }
    }

    private var pageProblemsSection: some View {
        Section("What went wrong?") {
            ChipFlowLayout(spacing: 8) {
                ForEach(XenonPageProblem.allCases) { problem in
                    let selected = draft.picks(problem)
                    SelectableChip(title: problem.label, selected: selected) {
                        store.edit { $0.toggle(problem) }
                    }
                    .disabled(!store.isEditable)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var generalTypeSection: some View {
        Section {
            Picker("Type", selection: Binding(
                get: { draft.kind },
                set: { kind in store.edit { $0.kind = kind } }
            )) {
                ForEach(FeedbackKind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!store.isEditable)
        }
    }

    private var generalAreasSection: some View {
        Section("Area (optional)") {
            ChipFlowLayout(spacing: 8) {
                ForEach(XenonFeedbackArea.allCases) { area in
                    let selected = draft.picks(area)
                    SelectableChip(title: area.label, selected: selected) {
                        store.edit { $0.toggle(area) }
                    }
                    .disabled(!store.isEditable)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var detailsSection: some View {
        Section {
            if !isPageMode {
                TextField("Title (optional)", text: Binding(
                    get: { draft.title },
                    set: { value in store.edit { $0.title = value } }
                ))
                .disabled(!store.isEditable)
            }
            TextField(
                isPageMode ? "Notes (optional unless Other is chosen)" : "What happened and what you expected",
                text: Binding(
                    get: { draft.notes },
                    set: { value in store.edit { $0.notes = value } }
                ),
                axis: .vertical
            )
            .lineLimit(4...10)
            .disabled(!store.isEditable)
            if let validation = draft.validationError {
                Text(validation)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(isPageMode ? "Notes" : "Details")
        }
    }

    private var screenshotsSection: some View {
        Section {
            if isPageMode, !isPrivateTab, tab?.url != nil {
                Button {
                    guard let tab else { return }
                    isCapturingPage = true
                    Task {
                        if let pngData = await tab.captureFeedbackSnapshot() {
                            await store.addImage(pngData, format: .png)
                        }
                        isCapturingPage = false
                    }
                } label: {
                    HStack {
                        Label("Attach Current Page Screenshot", systemImage: "camera.viewfinder")
                        if isCapturingPage {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(!canCaptureCurrentPage)
            }

            PhotosPicker(
                selection: $pickedPhotos,
                maxSelectionCount: max(1, remainingImageSlots),
                matching: .images
            ) {
                Label("Choose Photo", systemImage: "photo.on.rectangle")
            }
            .disabled(!store.isEditable || remainingImageSlots == 0)

            if !draft.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(draft.images) { image in
                            imageThumbnail(image)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            if let imageError = store.imageError {
                Text(imageError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Screenshots (\(draft.images.count)/\(XenonFeedbackDraft.maxImages))")
        } footer: {
            Text("Attached images are stripped of EXIF, GPS, and camera metadata before upload.")
        }
    }

    private func imageThumbnail(_ image: PreparedFeedbackImage) -> some View {
        let uiImage = UIImage(contentsOfFile: store.imageURL(for: image).path)
        return ZStack(alignment: .topTrailing) {
            Group {
                if let uiImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.secondary.opacity(0.2)
                        .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                }
            }
            .frame(width: 84, height: 84)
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
            if metricCount > 0 {
                Text("Includes app and OS versions, Shields/filter state, layout settings, and \(metricCount) recent allowlisted crash or hang stack summaries. Never includes history, cookies, open tabs, or Kagi tokens.")
            } else {
                Text("Includes app and OS versions, Shields/filter state, and layout settings. Never includes history, cookies, open tabs, or Kagi tokens.")
            }
        }
    }
}

private struct SelectableChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                }
                Text(title)
                    .font(.subheadline)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12))
            )
            .overlay(
                Capsule()
                    .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
            )
            .foregroundStyle(selected ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Simple wrapping horizontal flow layout for problem and area chips.
private struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0, currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, currentX + size.width)
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(usedWidth, maxWidth), height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
