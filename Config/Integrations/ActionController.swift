import UIKit
import UniformTypeIdentifiers

final class ActionController: UIViewController {
    private var started = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started, let context = extensionContext else { return }
        started = true
        let providers = context.inputItems.compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }.filter { $0.canLoadObject(ofClass: URL.self) }
        guard providers.count == 1, let provider = providers.first,
              let name = Bundle.main.infoDictionary?["XenonAction"] as? String,
              let action = BrowserEntry.Action(rawValue: name) else {
            context.cancelRequest(withError: URLError(.badURL))
            return
        }
        _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
            Task { @MainActor in await self?.receive(url, action: action) }
        }
    }

    private func receive(_ url: URL?, action: BrowserEntry.Action) async {
        guard let context = extensionContext, let scene = view.window?.windowScene else { return }
        do {
            guard let url else { throw URLError(.badURL) }
            let file = try await Task.detached { try BrowserEntry.submit(url, action: action) }.value
            guard view.window != nil, !isBeingDismissed else {
                await Task.detached { try? FileManager.default.removeItem(at: file) }.value
                return
            }
            if action == .open {
                // NSExtensionContext.open refuses Action requests. The public scene API works on
                // tested systems, but Apple does not guarantee containing-app launch here.
                let request = BrowserEntry.link("open/" + file.deletingPathExtension().lastPathComponent)
                guard await scene.open(request, options: nil) else {
                    await Task.detached { try? FileManager.default.removeItem(at: file) }.value
                    throw URLError(.unsupportedURL)
                }
            }
            context.completeRequest(returningItems: nil)
        } catch {
            let alert = UIAlertController(title: action == .open ? "Couldn’t open Xenon" : "Couldn’t save link",
                                          message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in context.cancelRequest(withError: error) })
            present(alert, animated: true)
        }
    }
}
