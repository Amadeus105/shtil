import SwiftUI
import WebKit

/// Страница-карточка и нижняя панель. Свайп по строке адреса листает вкладки.
struct FrontView: View {
    @Environment(BrowserModel.self) private var model
    @State private var shift: CGFloat = 0
    @State private var lift: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var settling = false

    private var compact: Bool { model.activePage?.compact ?? false }

    var body: some View {
        VStack(spacing: compact ? 2 : 6) {
            ZStack {
                if shift > 0, model.neighbour(-1).exists {
                    preview(model.neighbour(-1).tab).offset(x: shift - step)
                }
                if shift < 0, model.neighbour(1).exists {
                    preview(model.neighbour(1).tab).offset(x: shift + step)
                }
                current.offset(x: shift)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .padding(.horizontal, 7)
            .scaleEffect(1 - min(0.25, lift / 900), anchor: .top)
            BarView(compact: compact, dragged: dragged, released: released)
        }
        .padding(.top, 4)
        .animation(.calm, value: compact)
    }

    private var step: CGFloat { width + 14 }

    @ViewBuilder private var current: some View {
        if let page = model.activePage {
            PageCard(page: page).id(page.id)
        } else {
            StartView().card()
        }
    }

    @ViewBuilder private func preview(_ tab: BrowserTab?) -> some View {
        if let tab { ShotView(tab: tab).card() } else { StartView().card() }
    }

    private func dragged(_ axis: Axis, _ move: CGSize) {
        guard !settling else { return }
        if axis == .horizontal {
            if shift == 0 { model.snap() }
            // За последней вкладкой тянется туго.
            let free = model.neighbour(move.width > 0 ? -1 : 1).exists
            shift = free ? move.width : move.width / 4
        } else {
            lift = max(0, -move.height)
        }
    }

    private func released(_ axis: Axis, _ move: CGSize, _ speed: CGSize) {
        guard !settling else { return }
        if axis == .vertical {
            if lift > 70 || speed.height < -500 {
                model.snap()
                model.layer = .deck
            }
            withAnimation(.calm) { lift = 0 }
            return
        }
        let far = abs(move.width) > width * 0.3
        let fast = abs(speed.width) > 450 && (speed.width > 0) == (move.width > 0)
        let direction = move.width > 0 ? -1 : 1
        let next = model.neighbour(direction)
        guard far || fast, next.exists else {
            withAnimation(.calm) { shift = 0 }
            return
        }
        settling = true
        withAnimation(.snappy(duration: 0.28)) {
            shift = CGFloat(-direction) * step
        } completion: {
            model.activate(next.tab)
            shift = 0
            settling = false
        }
    }
}

extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// Последний снимок страницы: виден во время жеста и в списке вкладок.
struct ShotView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.theme) private var theme
    let tab: BrowserTab

    var body: some View {
        if let shot = model.shots[tab.id] {
            Color.clear.overlay(alignment: .top) {
                Image(uiImage: shot).resizable().scaledToFill()
            }
            .clipped()
        } else {
            ZStack {
                Color(uiColor: .systemBackground)
                VStack(spacing: 10) {
                    SiteIcon(host: tab.host, size: 52)
                    Text(tab.host).font(.footnote).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 8)
                }
            }
        }
    }
}

struct PageCard: View {
    @Environment(\.theme) private var theme
    let page: Page

    var body: some View {
        ZStack {
            WebContainer(webView: page.webView)
            if let failure = page.failure {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 44)).foregroundStyle(.secondary)
                    Text("Страница не открылась").font(.system(.title2, design: .rounded, weight: .bold))
                    Text(failure).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Повторить") { page.reload() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
                .foregroundStyle(.primary)
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground))
            }
        }
        .card()
    }
}

struct WebContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> Holder { Holder() }
    func updateUIView(_ holder: Holder, context: Context) { holder.hold(webView) }

    final class Holder: UIView {
        func hold(_ view: UIView) {
            guard view.superview !== self else { return }
            subviews.forEach { $0.removeFromSuperview() }
            addSubview(view)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            subviews.forEach { $0.frame = bounds }
        }
    }
}
