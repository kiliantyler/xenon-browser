import QuickLook
import UIKit
import WebKit

extension BrowserTab {
    private var outputView: WKWebView? {
        guard isDisplayedInWindow(), !isPrivateLocked(), pageError == nil,
              let view = loadedWebView, view.window != nil else { return nil }
        return view
    }

    func shareWebPage() {
        guard let view = outputView, continuationURL != nil, let url = shareableURL,
              let root = view.window?.rootViewController else { return }
        let sheet = UIActivityViewController(activityItems: [url, view], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        root.present(sheet, animated: true)
    }

    func printPage() {
        guard let view = outputView, UIPrintInteractionController.isPrintingAvailable else { return }
        let printer = UIPrintInteractionController.shared
        let formatter = view.viewPrintFormatter()
        activePrintFormatter = formatter
        printer.printFormatter = formatter
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = isPrivate ? "Page" : title
        printer.printInfo = info
        printer.present(from: view.bounds, in: view, animated: true) { controller, _, _ in
            if controller.printFormatter === formatter { controller.printFormatter = nil }
        }
    }

    func dismissPageOutput() {
        presentedDocument?.cancel()
        presentedDocument = nil
        if let formatter = activePrintFormatter, UIPrintInteractionController.shared.printFormatter === formatter {
            UIPrintInteractionController.shared.dismiss(animated: false)
            UIPrintInteractionController.shared.printFormatter = nil
        }
        activePrintFormatter = nil
    }

    func present(_ document: PageDocument, markup: Bool) {
        // Reserve the tab before presenting. UIKit may attach its controller on a later turn.
        guard presentedDocument == nil, let root = outputView?.window?.rootViewController,
              root.presentedViewController == nil else { return }
        presentedDocument = document
        if markup {
            let preview = QLPreviewController()
            preview.dataSource = document
            preview.delegate = document
            document.show(preview, from: root)
        } else {
            document.export(from: root)
        }
    }

    func exportPDF(markup: Bool) async {
        guard let view = outputView, let root = view.window?.rootViewController else { return }
        let page = url
        let config = WKPDFConfiguration()
        config.rect = CGRect(origin: .zero, size: view.scrollView.contentSize)
        do {
            let data = try await view.pdf(configuration: config)
            guard outputView === view, url == page else { return }
            let document = try await Task.detached { try PageDocument(data: data) }.value
            guard outputView === view, url == page else { return }
            present(document, markup: markup)
        } catch {
            guard outputView === view else { return }
            let alert = UIAlertController(title: "Couldn’t create PDF", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            root.present(alert, animated: true)
        }
    }
}

/// Quick Look needs an editable file URL. Only an explicit Files export survives dismissal.
final class PageDocument: NSObject, QLPreviewControllerDataSource, @MainActor QLPreviewControllerDelegate,
                                  UIDocumentPickerDelegate, @unchecked Sendable {
    let file: URL
    @MainActor private var retained: PageDocument?
    @MainActor private weak var presenter: UIViewController?
    @MainActor private var edited = false
    @MainActor private weak var controller: UIViewController?

    nonisolated init(data: Data) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        file = directory.appending(path: "Page.pdf")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }

    deinit {
        Task.detached { [file] in try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    }

    @MainActor func show(_ controller: UIViewController, from root: UIViewController) {
        guard root.presentedViewController == nil else { return }
        retained = self
        self.controller = controller
        presenter = root
        root.present(controller, animated: true)
    }

    @MainActor func cancel() {
        // A dismissal callback must never present a second controller over the private lock.
        presenter = nil
        edited = false
        controller?.viewIfLoaded?.isHidden = true
        controller?.presentingViewController?.dismiss(animated: false)
        retained = nil
    }

    @MainActor func export(from root: UIViewController) {
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = self
        show(picker, from: root)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
        file as NSURL
    }
    func previewController(_ controller: QLPreviewController,
                           editingModeFor item: any QLPreviewItem) -> QLPreviewItemEditingMode { .updateContents }
    func previewController(_ controller: QLPreviewController, didUpdateContentsOf item: any QLPreviewItem) {
        edited = true
    }
    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        retained = nil
        if edited, let presenter { export(from: presenter) }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { retained = nil }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { retained = nil }
}
