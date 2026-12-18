import SwiftUI
import XenonCore

/// The paper and ink belong to the article. The controls keep the current browser palette.
struct ReaderAppearance: View {
    enum Paper: String, CaseIterable {
        case auto, white, sepia, black, rose, lavender, sky, sage

        var colors: (paper: Int, ink: Int)? {
            switch self {
            case .auto: nil
            case .white: (0xffffff, 0x202124)
            case .sepia: (0xf7ecd6, 0x483621)
            case .black: (0x090909, 0xeeeeee)
            case .rose: (0xfbe7e8, 0x442931)
            case .lavender: (0xeee8fa, 0x332b47)
            case .sky: (0xe4f1fc, 0x21384a)
            case .sage: (0xe4f0e4, 0x243d30)
            }
        }
    }

    enum Face: String, CaseIterable {
        case serif = "New York", sans = "San Francisco", georgia = "Georgia", charter = "Charter", mono = "Mono"

        var css: String {
            switch self {
            case .serif: "ui-serif, Georgia, serif"
            case .sans: "system-ui, sans-serif"
            case .georgia: "Georgia, serif"
            case .charter: "Charter, serif"
            case .mono: "ui-monospace, monospace"
            }
        }
    }

    private static let paperKey = "xenon.reader.theme"
    private static let faceKey = "xenon.reader.font"
    private static let scaleKey = "xenon.reader.scale"
    private static let sizes = 75...200

    static func preferences(_ defaults: UserDefaults, traits: UITraitCollection) -> [String: Any] {
        let paper = defaults.string(forKey: paperKey).flatMap(Paper.init(rawValue:)) ?? .auto
        let face = defaults.string(forKey: faceKey).flatMap(Face.init(rawValue:)) ?? .serif
        let scale = defaults.integer(forKey: scaleKey)
        let base = UIFontMetrics(forTextStyle: .body).scaledValue(for: 19, compatibleWith: traits)
        var values: [String: Any] = ["face": face.css, "size": base * CGFloat(sizes.contains(scale) ? scale : 100) / 100]
        if let colors = paper.colors {
            values["paper"] = String(format: "#%06x", colors.paper)
            values["ink"] = String(format: "#%06x", colors.ink)
        }
        return values
    }

    @AppStorage(faceKey) private var face = Face.serif
    @AppStorage(scaleKey) private var scale = 100
    @Environment(\.browserAnimation) private var motion
    let hide: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            controls.fixedSize(horizontal: false, vertical: true)
            ScrollView { controls }
        }
        .frame(width: 280)
        .presentationCompactAdaptation(.popover)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Font", selection: $face) {
                    ForEach(Face.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                Spacer()
                BrowserControl(title: "Hide Reader", symbol: "doc.plaintext", feedback: .actionOwned, action: hide)
            }
            Divider()
            PaperPicker()
            Divider()
            HStack {
                BrowserControl(title: "Decrease text size", symbol: "textformat.size.smaller") { scale -= 5 }
                    .disabled(scale <= Self.sizes.lowerBound)
                Spacer()
                Text("\(scale)%").monospacedDigit().contentTransition(.numericText())
                    .animation(motion, value: scale)
                Spacer()
                BrowserControl(title: "Increase text size", symbol: "textformat.size.larger") { scale += 5 }
                    .disabled(scale >= Self.sizes.upperBound)
            }
        }
        .padding(16)
    }

    struct PaperPicker: View {
        @AppStorage(ReaderAppearance.paperKey) private var paper = Paper.auto
        @EnvironmentObject private var browser: BrowserStore
        @Environment(\.browserAnimation) private var motion
        var showsSample = false

        var body: some View {
            if showsSample {
                let colors = paper.colors
                Text("Along the winter tide")
                    .font(.system(.title2, design: .serif, weight: .bold))
                    .foregroundStyle(colors.map { Color(uiColor: XenonTheme.rgb($0.ink)) } ?? Color(uiColor: .label))
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(colors.map { Color(uiColor: XenonTheme.rgb($0.paper)) } ?? Color(uiColor: .systemBackground),
                                in: .rect(cornerRadius: 12))
                    .animation(motion, value: paper)
                    .accessibilityHidden(true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
                ForEach(Paper.allCases, id: \.self) { option in
                    AppearanceChoice(title: option.rawValue.capitalized, selected: paper == option,
                                     locked: false, tipTier: nil, compact: true, choose: {
                        guard paper != option else { return }
                        paper = option
                        browser.haptics.play(.tap)
                    }) {
                        if let colors = option.colors {
                            Circle().fill(Color(uiColor: XenonTheme.rgb(colors.paper)))
                                .overlay(Circle().stroke(.secondary.opacity(0.4)))
                        } else {
                            Image(systemName: "circle.lefthalf.filled").font(.largeTitle)
                                .opacity(paper == .auto ? 0.25 : 1)
                        }
                    }
                    .foregroundStyle(option == .black ? Color.white : option == .auto ? Color.primary : Color.black)
                    .help(option.rawValue.capitalized)
                }
            }
        }
    }
}
