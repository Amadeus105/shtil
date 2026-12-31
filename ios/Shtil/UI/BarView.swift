import SwiftUI

struct BarView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.theme) private var theme
    let compact: Bool
    let dragged: (Axis, CGSize) -> Void
    let released: (Axis, CGSize, CGSize) -> Void
    @State private var axis: Axis?
    @State private var origin = CGSize.zero
    @GestureState private var isDragging = false

    private var page: Page? { model.activePage }

    var body: some View {
        HStack(spacing: 7) {
            if !compact {
                RoundButton(symbol: "sidebar.left", title: "Пространства и вкладки") {
                    model.layer = .side
                }
                .accessibilityIdentifier("side")
                if page?.canGoBack == true {
                    RoundButton(symbol: "chevron.left", title: "Назад") { page?.webView.goBack() }
                }
            }
            pill
            if !compact {
                if model.active == nil {
                    RoundButton(symbol: "square.on.square", title: "Все вкладки") { model.layer = .deck }
                } else {
                    RoundButton(symbol: "ellipsis", title: "Действия") { model.sheet = .page }
                        .accessibilityIdentifier("more")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, compact ? 0 : 4)
    }

    private var pill: some View {
        HStack(spacing: 7) {
            if let tab = model.active {
                if page?.isSecure == false {
                    Image(systemName: "lock.open.fill").font(.footnote).foregroundStyle(.red).accessibilityLabel("Без шифрования")
                }
                Text(page?.site ?? tab.host).fontWeight(.semibold).lineLimit(1).truncationMode(.head)
                if !compact, model.snapshot.shield, !model.isTrusted(tab.host) {
                    Image(systemName: "shield").font(.footnote).foregroundStyle(theme.soft)
                }
            } else {
                Image(systemName: "magnifyingglass")
                Text("Поиск или адрес").fontWeight(.semibold)
            }
        }
        .font(compact ? .footnote : .body)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .frame(height: compact ? 24 : 46)
        .background(compact ? .clear : theme.glass)
        .overlay(alignment: .bottomLeading) {
            if let page, page.isLoading {
                GeometryReader { box in
                    theme.accent.frame(width: box.size.width * page.progress)
                }
                .frame(height: 3)
                .animation(.easeOut(duration: 0.25), value: page.progress)
            }
        }
        .clipShape(Capsule())
        .contentShape(Rectangle())
        .onTapGesture {
            if compact { page?.compact = false } else { model.layer = .search(replacing: model.active?.id) }
        }
        .gesture(drag)
        .onChange(of: isDragging) { _, now in
            // Жест мог забрать себе iPhone, например для выхода на экран «Домой».
            guard !now, let axis else { return }
            released(axis, .zero, .zero)
            self.axis = nil
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("address")
        .accessibilityHint("Открывает поиск")
        .accessibilityAction(named: "Следующая вкладка") { go(1) }
        .accessibilityAction(named: "Предыдущая вкладка") { go(-1) }
        .accessibilityAction(named: "Все вкладки") { model.layer = .deck }
    }

    private func go(_ step: Int) {
        let next = model.neighbour(step)
        if next.exists { model.activate(next.tab) }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($isDragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                let move = value.translation
                if axis == nil {
                    axis = abs(move.width) > abs(move.height) ? .horizontal : .vertical
                    // Отсчёт с этой точки, чтобы карточка не прыгала в начале жеста.
                    origin = move
                }
                dragged(axis ?? .horizontal, CGSize(width: move.width - origin.width, height: move.height - origin.height))
            }
            .onEnded { value in
                let move = value.translation
                released(axis ?? .horizontal, CGSize(width: move.width - origin.width, height: move.height - origin.height), value.velocity)
                axis = nil
            }
    }
}
