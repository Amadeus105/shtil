import SwiftUI

/// Спокойное море в цвете пространства.
struct StartView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var recent: [Visit] = []

    var body: some View {
        ZStack(alignment: .topLeading) {
            Horizon(theme: theme).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(greeting).font(.system(size: 34, weight: .bold, design: .rounded))
                Text(model.space?.isPrivate == true ? "История и вкладки отсюда не сохраняются." : model.space?.name ?? "")
                Spacer()
                ForEach(recent) { visit in
                    Button {
                        if let url = URL(string: visit.url) { model.open(url) }
                    } label: {
                        HStack(spacing: 12) {
                            SiteIcon(host: visit.host)
                            Text(visit.title).fontWeight(.medium).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 52)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(Pressed())
                }
            }
            .padding(20)
            .padding(.top, 14)
        }
        .onAppear(perform: refresh)
        .onChange(of: model.snapshot.space) { refresh() }
    }

    private func refresh() {
        guard model.space?.isPrivate != true else { return recent = [] }
        let open = Set((model.space?.all ?? []).map(\.url))
        let visits = model.ask("history", ["text": ""], as: [Visit].self) ?? []
        recent = Array(visits.filter { !open.contains($0.url) }.prefix(3))
    }

    private var greeting: String {
        if model.space?.isPrivate == true { return "Приватно" }
        switch Calendar.current.component(.hour, from: .now) {
        case 0..<5: return "Тихой ночи"
        case 5..<12: return "Доброе утро"
        case 12..<18: return "Добрый день"
        default: return "Добрый вечер"
        }
    }
}

struct Horizon: View {
    let theme: Theme

    var body: some View {
        Canvas { context, size in
            // Рисунок сделан на листе 400 × 520 и заполняет карточку целиком.
            let scale = max(size.width / 400, size.height / 520)
            context.translateBy(x: (size.width - 400 * scale) / 2, y: (size.height - 520 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            func fill(_ color: Color, _ draw: (inout Path) -> Void) {
                var path = Path()
                draw(&path)
                context.fill(path, with: .color(color))
            }
            func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

            context.fill(Path(CGRect(x: 0, y: 0, width: 400, height: 322)), with: .linearGradient(
                Gradient(colors: [theme.skyTop, theme.skyLow]), startPoint: .zero, endPoint: point(0, 322)))
            fill(Color(red: 1, green: 0.965, blue: 0.88)) { $0.addEllipse(in: CGRect(x: 216, y: 224, width: 92, height: 92)) }
            fill(theme.shore) { path in
                path.move(to: point(0, 320))
                path.addLine(to: point(0, 298))
                path.addCurve(to: point(84, 276), control1: point(30, 288), control2: point(52, 272))
                path.addCurve(to: point(162, 302), control1: point(116, 280), control2: point(128, 296))
                path.addCurve(to: point(224, 320), control1: point(196, 308), control2: point(202, 310))
                path.closeSubpath()
            }
            context.fill(Path(CGRect(x: 0, y: 318, width: 400, height: 202)), with: .linearGradient(
                Gradient(colors: [theme.seaTop, theme.seaLow]), startPoint: point(0, 318), endPoint: point(0, 520)))
            let glints: [(Double, Double, Double)] = [(222, 326, 82), (234, 342, 60), (214, 360, 96), (236, 382, 54), (220, 406, 84), (244, 434, 40)]
            for (x, y, width) in glints {
                fill(Color(red: 1, green: 0.95, blue: 0.84).opacity(0.55)) { path in
                    path.move(to: point(x, y))
                    path.addLine(to: point(x + width, y))
                    path.addLine(to: point(x + width * 0.86, y + 6))
                    path.addLine(to: point(x + width * 0.12, y + 6))
                    path.closeSubpath()
                }
            }
            fill(theme.hull) { path in
                path.move(to: point(104, 366))
                path.addLine(to: point(158, 366))
                path.addCurve(to: point(136, 382), control1: point(154, 378), control2: point(146, 382))
                path.addLine(to: point(122, 382))
                path.addCurve(to: point(104, 366), control1: point(112, 382), control2: point(106, 376))
            }
            fill(Color(red: 1, green: 0.99, blue: 0.965)) { path in
                path.move(to: point(129, 312))
                path.addLine(to: point(129, 360))
                path.addLine(to: point(107, 360))
                path.addCurve(to: point(129, 312), control1: point(115, 348), control2: point(123, 332))
            }
            fill(Color(red: 0.9, green: 0.875, blue: 0.81)) { path in
                path.move(to: point(134, 320))
                path.addCurve(to: point(151, 360), control1: point(142, 332), control2: point(148, 346))
                path.addLine(to: point(134, 360))
                path.closeSubpath()
            }
        }
    }
}
