import MurmelCore
import SwiftUI

/// Colours, fonts and the parts every page is made of.
enum Theme {
    private static func color(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let (red, green, blue) = appearance.isDark ? dark : light
            return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        })
    }

    static func color(_ light: Int, _ dark: Int) -> Color {
        func parts(_ hex: Int) -> (Double, Double, Double) { (Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255) }
        return color(parts(light), parts(dark))
    }

    /// What lies behind everything, the sheet with the content, and the cards on it.
    static let desk = color((0.945, 0.953, 0.961), (0.075, 0.082, 0.094))
    static let page = color((0.990, 0.993, 0.996), (0.112, 0.121, 0.137))
    static let card = color((1, 1, 1), (0.149, 0.160, 0.180))
    static let ink = color((0.075, 0.100, 0.140), (0.930, 0.945, 0.960))
    /// On `ink`.
    static let paper = color((1, 1, 1), (0.075, 0.100, 0.140))
    static let accent = color((0.035, 0.400, 0.580), (0.380, 0.800, 0.860))
    static let line = ink.opacity(0.10)
    static let soft = ink.opacity(0.055)
    static let red = color((0.830, 0.180, 0.180), (1.0, 0.420, 0.400))
    static let orange = color((0.720, 0.380, 0.020), (1.0, 0.680, 0.300))

    // The colours of the icon.
    static let navy = Color(red: 0.045, green: 0.150, blue: 0.330)
    static let teal = Color(red: 0.075, green: 0.450, blue: 0.660)
    static let aqua = Color(red: 0.400, green: 0.850, blue: 0.870)

    /// From nothing to a lot, one hue.
    static let steps = [ink.opacity(0.07), color(0x87B9CC, 0x376A7F), color(0x5A9DB8, 0x3F88A0), color(0x2F7F9F, 0x56A9BF), color(0x09587C, 0x8AD6E2)]

    static let width: CGFloat = 860
    static let title = Font.system(size: 26, weight: .semibold)
    static let heading = Font.system(size: 22, weight: .regular, design: .serif)
    static let body = Font.system(size: 13.5)
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension View {
    func card(_ radius: CGFloat = 14) -> some View {
        background(Theme.card, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.line) }
    }

    func pageWidth() -> some View {
        padding(EdgeInsets(top: 30, leading: 36, bottom: 48, trailing: 36))
            .frame(maxWidth: Theme.width + 72, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}

// MARK: Buttons

/// The one thing to do on a page.
struct InkButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.paper).lineLimit(1)
            .padding(.horizontal, 14).frame(height: 32)
            .background(Theme.ink.opacity(configuration.isPressed ? 0.75 : 1), in: .rect(cornerRadius: 9))
            .contentShape(.rect(cornerRadius: 9))
            .opacity(isEnabled ? 1 : 0.35)
    }
}

struct SoftButtonStyle: ButtonStyle {
    var isRound = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
            .padding(.horizontal, isRound ? 0 : 12).frame(width: isRound ? 32 : nil, height: 32)
            .background(Theme.ink.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.10 : 0.055), in: .rect(cornerRadius: 9))
            .contentShape(.rect(cornerRadius: 9))
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovered = $0 }
    }
}

/// Only a symbol or a word, until the pointer is on it.
struct QuietButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isHovered ? Theme.ink : Theme.ink.opacity(0.6))
            .padding(5)
            .background(Theme.ink.opacity(configuration.isPressed ? 0.14 : isHovered ? 0.07 : 0), in: .rect(cornerRadius: 7))
            .contentShape(.rect(cornerRadius: 7))
            .onHover { isHovered = $0 }
    }
}

extension ButtonStyle where Self == InkButtonStyle { static var ink: Self { .init() } }
extension ButtonStyle where Self == SoftButtonStyle {
    static var soft: Self { .init() }
    static var softRound: Self { .init(isRound: true) }
}
extension ButtonStyle where Self == QuietButtonStyle { static var quiet: Self { .init() } }

// MARK: Parts

/// Title on the left, buttons on the right.
struct PageHeader<Actions: View>: View {
    let title: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(Theme.title).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            actions
        }
        .frame(minHeight: 32)
    }
}

extension PageHeader where Actions == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// Words with a line below the chosen one.
struct Tabs<Value: Hashable>: View {
    @Binding var selection: Value
    let items: [(value: Value, name: String)]
    @Namespace private var space

    var body: some View {
        HStack(spacing: 22) {
            ForEach(items, id: \.value) { item in
                let isSelected = item.value == selection
                Button { withAnimation(.snappy(duration: 0.2)) { selection = item.value } } label: {
                    Text(item.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink.opacity(isSelected ? 1 : 0.55))
                        .padding(.vertical, 9)
                        .overlay(alignment: .bottom) {
                            if isSelected { Rectangle().fill(Theme.ink).frame(height: 1.5).matchedGeometryEffect(id: "line", in: space) }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1).allowsHitTesting(false) }
    }
}

/// The keys of a shortcut, one beside the other.
struct KeyCaps: View {
    let parts: [String]

    init(_ combo: KeyCombo) { parts = combo.parts }
    init(_ parts: [String]) { self.parts = parts }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(parts, id: \.self) { part in
                Text(part).font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 6).frame(minWidth: 22, minHeight: 21)
                    .background(Theme.card, in: .rect(cornerRadius: 5))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.ink.opacity(0.18)) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A field to search in the list of a page.
struct SearchField: View {
    @Binding var text: String
    var prompt = "Search"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10).frame(height: 32)
        .background(Theme.soft, in: .rect(cornerRadius: 9))
    }
}

/// What a page says while there is nothing on it.
struct EmptyNote<Actions: View>: View {
    let title: String
    let symbol: String
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(text).font(Theme.body).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack { actions }.padding(.top, 4)
        }
        .padding(.vertical, 44)
        .frame(maxWidth: .infinity)
    }
}

extension EmptyNote where Actions == EmptyView {
    init(title: String, symbol: String, text: String) { self.init(title: title, symbol: symbol, text: text) { EmptyView() } }
}

struct Switch: View {
    @Binding var isOn: Bool
    var label: String

    var body: some View { Toggle(label, isOn: $isOn).toggleStyle(.switch).labelsHidden().tint(Theme.accent) }
}

// MARK: Banner

/// Says in one sentence what a page is for. The user can close it for good.
struct Banner<Actions: View>: View {
    let id: String
    /// The part between two stars is set in italics.
    let headline: String
    let text: String
    @Bindable var preferences = Preferences.shared
    @ViewBuilder let actions: Actions

    var body: some View {
        if !preferences.closedBanners.contains(id) {
            VStack(alignment: .leading, spacing: 8) {
                Text(LocalizedStringKey(headline)).font(.system(size: 24, design: .serif)).fixedSize(horizontal: false, vertical: true)
                Text(text).font(Theme.body).opacity(0.85).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { actions }.padding(.top, 6)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: 440, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
            .background { MarbleArt(seed: id) }
            .clipShape(.rect(cornerRadius: 16))
            .overlay(alignment: .topTrailing) {
                Button("Close", systemImage: "xmark") { withAnimation(.snappy) { _ = preferences.closedBanners.insert(id) } }
                    .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                    .padding(8).contentShape(.rect).padding(6).help("Do not show again")
            }
            .environment(\.colorScheme, .dark)
        }
    }
}

extension Banner where Actions == EmptyView {
    init(id: String, headline: String, text: String) { self.init(id: id, headline: headline, text: text) { EmptyView() } }
}

/// White on the picture of a banner.
struct BannerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.navy)
            .padding(.horizontal, 14).frame(height: 32)
            .background(.white.opacity(configuration.isPressed ? 0.75 : 0.95), in: .rect(cornerRadius: 9))
            .contentShape(.rect(cornerRadius: 9))
    }
}

/// Glass marbles on deep water, the world of the icon. Always the same for the same `seed`.
struct MarbleArt: View {
    let seed: String

    private var numbers: [Double] {
        var state = seed.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        return (0..<24).map { _ in
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Double(state % 1_000) / 1_000
        }
    }

    var body: some View {
        let numbers = numbers
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                MeshGradient(
                    width: 3, height: 3,
                    points: [
                        [0, 0], [0.5, 0], [1, 0], [0, 0.5], [Float(0.35 + 0.3 * numbers[0]), Float(0.35 + 0.3 * numbers[1])], [1, 0.5], [0, 1], [0.5, 1], [1, 1],
                    ],
                    colors: [
                        Theme.navy, Theme.navy, Theme.teal, Theme.navy, Theme.teal.mix(with: Theme.navy, by: 0.45), Theme.aqua.mix(with: Theme.teal, by: 0.45),
                        Theme.navy.mix(with: .black, by: 0.25), Theme.teal.mix(with: Theme.navy, by: 0.5), Theme.teal,
                    ])
                ForEach(0..<5, id: \.self) { index in
                    let width = size.height * (0.24 + 0.62 * numbers[index * 3 + 2])
                    Marble(hue: numbers[index * 3 + 3])
                        .frame(width: width, height: width)
                        .position(x: size.width * (0.60 + 0.42 * (Double(index) + numbers[index * 3 + 4]) / 5), y: size.height * (0.12 + 0.8 * numbers[index * 3 + 5]))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct Marble: View {
    /// 0 is aqua, 1 is deep blue.
    var hue = 0.4

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack {
                Circle().fill(
                    RadialGradient(
                        colors: [Theme.aqua.mix(with: Theme.teal, by: hue), Theme.teal.mix(with: Theme.navy, by: hue), Theme.navy], center: UnitPoint(x: 0.42, y: 0.72),
                        startRadius: 0, endRadius: width * 0.72))
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .frame(width: width * 0.66, height: width * 0.34).offset(y: -width * 0.29)
                Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: max(0.5, width * 0.012))
            }
            .shadow(color: .black.opacity(0.28), radius: width * 0.06, y: width * 0.05)
        }
    }
}

/// The mark in the sidebar: a marble with the wave of the icon.
struct Logo: View {
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            Marble(hue: 0.35)
            HStack(spacing: size * 0.05) {
                ForEach([0.3, 0.62, 1, 0.55, 0.25], id: \.self) { height in Capsule().fill(.white).frame(width: size * 0.065, height: size * 0.46 * height) }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
