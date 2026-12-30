import SwiftUI

/// Цвета считаются из одного тона пространства в OKLCH, поэтому любой тон выглядит ровно.
/// Каждый тон считается один раз: во время жестов экран перерисовывается до 120 раз в секунду.
struct Theme: Equatable {
    let hue: Double
    let water, deep, ink, soft, accent, onAccent, glass, press: Color
    let skyTop, skyLow, seaTop, seaLow, shore, hull: Color
    let background: LinearGradient

    init(hue: Double = 200) {
        func pair(_ l: Double, _ c: Double, _ darkL: Double, _ darkC: Double, shift: Double = 0) -> Color {
            Self.dynamic(Self.oklch(l, c, hue + shift), Self.oklch(darkL, darkC, hue + shift))
        }
        self.hue = hue
        water = pair(0.87, 0.065, 0.27, 0.045)
        deep = pair(0.77, 0.095, 0.19, 0.04, shift: 22)
        ink = pair(0.27, 0.06, 0.95, 0.015)
        soft = pair(0.42, 0.06, 0.77, 0.03)
        accent = pair(0.50, 0.13, 0.80, 0.11)
        onAccent = pair(1, 0, 0.20, 0.05)
        glass = Self.dynamic(UIColor(white: 1, alpha: 0.5), UIColor(white: 1, alpha: 0.1))
        press = Self.dynamic(UIColor(white: 1, alpha: 0.85), UIColor(white: 1, alpha: 0.2))
        skyTop = pair(0.80, 0.085, 0.20, 0.05)
        skyLow = Self.dynamic(Self.oklch(0.96, 0.035, 70), Self.oklch(0.42, 0.08, hue + 40))
        seaTop = pair(0.72, 0.09, 0.34, 0.07)
        seaLow = pair(0.40, 0.085, 0.14, 0.03)
        shore = pair(0.72, 0.06, 0.27, 0.05)
        hull = pair(0.33, 0.07, 0.10, 0.02)
        background = LinearGradient(colors: [water, deep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func == (one: Theme, other: Theme) -> Bool { one.hue == other.hue }

    @MainActor private static var made: [Double: Theme] = [:]

    @MainActor static func of(_ hue: Double) -> Theme {
        if let theme = made[hue] { return theme }
        let theme = Theme(hue: hue)
        made[hue] = theme
        return theme
    }

    static func swatch(_ hue: Double) -> Color { Color(uiColor: oklch(0.72, 0.12, hue)) }

    /// Постоянный цвет сайта, пока нет его значка.
    static func site(_ host: String) -> Color {
        let seed = host.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) % 360 }
        return Color(uiColor: oklch(0.48, 0.09, Double(seed)))
    }

    private static func dynamic(_ light: UIColor, _ dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    static func oklch(_ lightness: Double, _ chroma: Double, _ hue: Double) -> UIColor {
        let angle = hue * .pi / 180
        let a = chroma * cos(angle), b = chroma * sin(angle)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        func channel(_ value: Double) -> CGFloat {
            let v = min(1, max(0, value))
            return CGFloat(v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055)
        }
        return UIColor(
            red: channel(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            green: channel(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            blue: channel(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
            alpha: 1
        )
    }
}

extension EnvironmentValues {
    @Entry var theme = Theme()
}

extension Animation {
    static let calm = Animation.spring(response: 0.38, dampingFraction: 0.88)
}

/// Движение за пальцем. Пружина после него подхватит скорость жеста.
@MainActor
func follow(_ change: () -> Void) {
    var transaction = Transaction()
    transaction.tracksVelocity = true
    withTransaction(transaction, change)
}

enum Glyph {
    static let all = ["wave", "case", "book", "leaf", "moon", "bolt", "note", "star"]

    static func symbol(_ name: String) -> String {
        switch name {
        case "case": "briefcase"
        case "book": "book"
        case "leaf": "leaf"
        case "moon": "moon"
        case "bolt": "bolt"
        case "note": "music.note"
        case "star": "star"
        case "mask": "eyeglasses"
        default: "water.waves"
        }
    }

    static func title(_ name: String) -> String {
        switch name {
        case "case": "Портфель"
        case "book": "Книга"
        case "leaf": "Лист"
        case "moon": "Луна"
        case "bolt": "Молния"
        case "note": "Нота"
        case "star": "Звезда"
        case "mask": "Очки"
        default: "Волны"
        }
    }
}

/// Круглая кнопка нижней панели.
struct RoundButton: View {
    let symbol: String
    let title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(Pressed())
        .accessibilityLabel(title)
    }
}

struct Pressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Значок сайта или цветная буква.
struct SiteIcon: View {
    @Environment(BrowserModel.self) private var model
    let host: String
    var size: CGFloat = 32

    var body: some View {
        Group {
            if let icon = model.icons[host] {
                Image(uiImage: icon).resizable().scaledToFit().background(.white)
            } else {
                Text(host.prefix(1).uppercased())
                    .font(.system(size: size * 0.48, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Theme.site(host))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
        .accessibilityHidden(true)
    }
}
