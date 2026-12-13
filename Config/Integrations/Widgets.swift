import SwiftUI
import WidgetKit

@main
struct XenonWidgets: WidgetBundle {
    var body: some Widget {
        SearchWidget()
        BrowserControl(path: "search", title: "Search Xenon", icon: "magnifyingglass")
        BrowserControl(path: "private", title: "New Private Tab", icon: "hand.raised")
        BrowserControl(path: "favorites", title: "Favorites", icon: "star")
    }
}

private struct BrowserControl: ControlWidget {
    let path: String
    let title: LocalizedStringResource
    let icon: String
    init() { self.init(path: "search", title: "Search Xenon", icon: "magnifyingglass") }
    init(path: String, title: LocalizedStringResource, icon: String) {
        self.path = path
        self.title = title
        self.icon = icon
    }
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Xenon." + path) {
            ControlWidgetButton(action: BrowserControlIntent(path)) {
                Label(String(localized: title), systemImage: icon)
            }
        }.displayName(title)
    }
}

private struct SearchWidget: Widget, TimelineProvider {
    struct Entry: TimelineEntry {
        let date = Date.now
        let favorites: [BrowserEntry.Favorite]
    }

    nonisolated func placeholder(in context: Context) -> Entry { Entry(favorites: []) }

    nonisolated func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(placeholder(in: context))
    }

    nonisolated func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        var favorites: [BrowserEntry.Favorite] = []
        if let folder = try? BrowserEntry.directory().deletingLastPathComponent(),
           let data = try? Data(contentsOf: folder.appending(path: "Favorites.json")),
           let items = try? JSONDecoder().decode([BrowserEntry.Favorite].self, from: data) { favorites = items }
        completion(Timeline(entries: [Entry(favorites: favorites)], policy: .never))
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Xenon.Search", provider: self) { entry in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Link(destination: BrowserEntry.link("search")) { Label("Search", systemImage: "magnifyingglass") }
                    Spacer()
                    Link(destination: BrowserEntry.link("private")) {
                        Image(systemName: "hand.raised").accessibilityLabel("New Private Tab")
                    }
                }.font(.headline)
                Divider()
                if entry.favorites.isEmpty {
                    Link("Favorites", destination: BrowserEntry.link("favorites"))
                }
                ForEach(entry.favorites.prefix(3)) { favorite in
                    Link(favorite.title, destination: BrowserEntry.link("favorite/\(favorite.id)"))
                        .font(.caption).lineLimit(1).privacySensitive()
                }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Search and Favorites")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
