import UIKit
import XenonCore

extension LinkApp {
    /// The apps Xenon can offer. `scripts/link-apps.cjs` writes the file.
    static let catalog: [LinkApp] = {
        guard let file = Bundle.main.url(forResource: "LinkApps", withExtension: "json"),
              let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([LinkApp].self, from: data)) ?? []
    }()

    /// The catalog apps iOS reports installed. It answers only for the schemes Info.plist lists, 50 at most.
    @MainActor static func installed() -> Set<String> {
        Set(catalog.filter { app in
            app.detect == true && app.schemes.first.flatMap { URL(string: "\($0)://") }
                .map(UIApplication.shared.canOpenURL) == true
        }.map(\.name))
    }

    /// Hands `url` to `app`, or to whichever app iOS has for it. False when none took it.
    @MainActor static func hand(_ url: URL, to app: LinkApp?) async -> Bool {
        let address = app?.address(for: url) ?? url
        // A web link goes only to an app that claims its site; iOS would send it to the browser otherwise.
        let web = address.scheme?.lowercased().hasPrefix("http") == true
        if web, await UIApplication.shared.open(address, options: [.universalLinksOnly: true]) { return true }
        guard !web || app?.direct == true else { return false }
        return await UIApplication.shared.open(address)
    }
}
