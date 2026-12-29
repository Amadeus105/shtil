import SwiftUI

struct RootView: View {
    @Environment(BrowserModel.self) private var model
    /// 0 — страница на месте, 1 — открыта боковая панель.
    @State private var side = 0.0
    @State private var sideStart: Double?

    private var theme: Theme { Theme(hue: model.space?.hue ?? 200) }
    private let peek: CGFloat = 58

    var body: some View {
        @Bindable var model = model
        GeometryReader { screen in
            let travel = screen.size.width - peek
            ZStack {
                theme.background.ignoresSafeArea()
                if side > 0 {
                    SideView()
                        .padding(.trailing, peek)
                }
                front(travel)
                if model.layer == .deck {
                    DeckView().transition(.opacity)
                }
                if case .search(let tab) = model.layer {
                    SearchView(replacing: tab).transition(.opacity)
                }
                ToastView()
            }
        }
        .foregroundStyle(theme.ink)
        .tint(theme.accent)
        .environment(\.theme, theme)
        .animation(.easeInOut(duration: 0.45), value: theme)
        .animation(.easeOut(duration: 0.2), value: model.layer)
        .preferredColorScheme(model.space?.isPrivate == true ? .dark : nil)
        .onChange(of: model.layer) { _, layer in
            withAnimation(.calm) { side = layer == .side ? 1 : 0 }
        }
        .sheet(item: $model.sheet) { kind in
            SheetView(kind: kind)
                .environment(model)
                .environment(\.theme, theme)
                .tint(theme.accent)
                .preferredColorScheme(model.space?.isPrivate == true ? .dark : nil)
        }
    }

    private func front(_ travel: CGFloat) -> some View {
        FrontView()
            .background { theme.background.ignoresSafeArea() }
            .overlay {
                if side > 0 {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { model.layer = nil }
                        .gesture(sideDrag(travel))
                        .accessibilityLabel("Закрыть панель")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("cover")
                }
            }
            .overlay(alignment: .leading) {
                // Если назад идти некуда, левый край открывает панель.
                if side == 0, model.activePage?.canGoBack != true {
                    Color.black.opacity(0.001)
                        .frame(width: 18)
                        .padding(.bottom, 70)
                        .gesture(sideDrag(travel))
                        .accessibilityHidden(true)
                }
            }
            .mask { RoundedRectangle(cornerRadius: 40 * side, style: .continuous).ignoresSafeArea() }
            .shadow(color: .black.opacity(0.25 * side), radius: 24)
            .scaleEffect(1 - 0.06 * side)
            .offset(x: travel * side)
    }

    private func sideDrag(_ travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { drag in
                let start = sideStart ?? side
                sideStart = start
                side = min(1, max(0.001, start + drag.translation.width / travel))
            }
            .onEnded { drag in
                sideStart = nil
                let speed = drag.velocity.width
                let open = abs(speed) > 400 ? speed > 0 : side > 0.4
                let layer: Layer? = open ? .side : nil
                withAnimation(.calm) { side = open ? 1 : 0 }
                if model.layer != layer { model.layer = layer }
            }
    }
}

struct ToastView: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        VStack {
            Spacer()
            if let toast = model.toast {
                HStack(spacing: 14) {
                    Text(toast.text).lineLimit(3)
                    if toast.undo > 0 {
                        Button("Вернуть") {
                            model.toast = nil
                            for _ in 0..<toast.undo { model.run("reopen") }
                        }
                        .fontWeight(.semibold)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.primary)
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
                .padding(.horizontal, 16)
                .padding(.bottom, 66)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: toast.id) {
                    AccessibilityNotification.Announcement(toast.text).post()
                    try? await Task.sleep(for: .seconds(toast.undo > 0 ? 5 : 3))
                    if !Task.isCancelled { model.toast = nil }
                }
            }
        }
        .animation(.calm, value: model.toast)
    }
}
