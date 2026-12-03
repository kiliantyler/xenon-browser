import SwiftUI

struct NewTabView: View {
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    @Binding var sheet: BrowserSheet?
    let controlsEdge: VerticalEdge
    let controlsHeight: CGFloat
    @State private var isAddingShortcut = false
    @State private var shortcutName = ""
    @State private var shortcutAddress = ""

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = proxy.size.width < 480 ? 20 : 32
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ZStack(alignment: .bottomLeading) {
                        Color(red: 0.12, green: 0.20, blue: 0.34)
                            .overlay {
                                Image("CoastRange")
                                    .resizable().scaledToFill()
                                    .accessibilityHidden(true)
                            }
                            .clipped()
                        LinearGradient(colors: [.clear, .black.opacity(0.48)],
                                       startPoint: .center, endPoint: .bottom)
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            if tab.isPrivate { Image(systemName: "hand.raised.fill") }
                            Text(tab.isPrivate ? "Private Browsing" : "Xenon")
                                .font(.system(size: tab.isPrivate ? 31 : 46, weight: .semibold, design: .serif))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, inset)
                        .frame(maxWidth: 700, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.bottom, 14)
                    }
                    .frame(height: min(310, max(118, proxy.size.height * 0.36) + (controlsEdge == .top ? controlsHeight : 0)))

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Shortcuts").font(.title3.bold())
                            Spacer()
                            BrowserControl(title: "Add shortcut", symbol: "plus") {
                                shortcutName = ""
                                shortcutAddress = ""
                                isAddingShortcut = true
                            }
                        }
                        if !browser.shortcuts.isEmpty {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 116))], alignment: .leading) {
                                ForEach(browser.shortcuts) { shortcut in
                                    Button {
                                        browser.navigate(shortcut.address, in: tab)
                                    } label: {
                                        VStack(spacing: 5) {
                                            Image(systemName: "globe")
                                                .frame(width: 44, height: 44)
                                                .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 13))
                                            Text(shortcut.title).font(.caption).lineLimit(1)
                                        }
                                    }
                                    .help(shortcut.title)
                                }
                            }
                        }

                        libraryRow("Bookmarks", icon: "bookmark", destination: .bookmarks)
                        libraryRow("History", icon: "clock.arrow.circlepath", destination: .history)
                    }
                    .padding(.horizontal, inset)
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .padding(.bottom, controlsEdge == .bottom ? controlsHeight : 16)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(XenonTheme.window)
        .sheet(isPresented: $isAddingShortcut) {
            NavigationStack {
                Form {
                    TextField("Name", text: $shortcutName)
                    TextField("URL", text: $shortcutAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                .navigationTitle("Add shortcut")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        BrowserControl(title: "Cancel", symbol: "xmark") { isAddingShortcut = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            browser.addShortcut(name: shortcutName, address: shortcutAddress)
                            isAddingShortcut = false
                        }
                        .disabled(shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                  shortcutAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func libraryRow(_ title: String, icon: String, destination: BrowserSheet) -> some View {
        Button {
            browser.select(tab)
            sheet = destination
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundStyle(.tint).frame(width: 22)
                Text(title).font(.body)
                Spacer()
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .help(title)
    }
}
