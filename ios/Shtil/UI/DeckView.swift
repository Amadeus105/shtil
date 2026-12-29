import SwiftUI

struct DeckView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let tabs = model.space?.all ?? []
        VStack(spacing: 0) {
            HStack {
                Text(model.space?.name ?? "").font(.system(.title, design: .rounded, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 16) {
                    ForEach(tabs) { thumb($0) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                if tabs.isEmpty { Text("Вкладок нет.").foregroundStyle(theme.soft).padding(.top, 40) }
            }
            .scrollIndicators(.hidden)
            HStack {
                RoundButton(symbol: "arrow.uturn.backward", title: "Вернуть закрытую вкладку") { model.run("reopen") }
                    .disabled(model.snapshot.closed.isEmpty)
                    .opacity(model.snapshot.closed.isEmpty ? 0.35 : 1)
                    .frame(width: 80, alignment: .leading)
                Spacer()
                Button { model.layer = .search(replacing: nil) } label: {
                    Image(systemName: "plus").font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(theme.onAccent)
                        .frame(width: 60, height: 48)
                        .background(theme.accent, in: Capsule())
                }
                .buttonStyle(Pressed())
                .accessibilityLabel("Новая вкладка")
                Spacer()
                Button("Готово") { model.layer = nil }.fontWeight(.semibold).frame(width: 80, height: 46, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
        }
        .background { theme.background.ignoresSafeArea() }
        .animation(.calm, value: tabs.map(\.id))
        .onAppear { model.snap() }
    }

    private func thumb(_ tab: BrowserTab) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button {
            model.activate(tab)
            model.layer = nil
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ShotView(tab: tab)
                    .aspectRatio(5 / 6, contentMode: .fit)
                    .clipShape(shape)
                    .overlay {
                        if tab.id == model.active?.id { shape.strokeBorder(theme.accent, lineWidth: 3) }
                    }
                HStack(spacing: 6) {
                    if tab.kind != .normal { Image(systemName: tab.kind == .pinned ? "pin.fill" : "star.fill").font(.caption) }
                    Text(tab.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                .padding(.horizontal, 4)
            }
        }
        .buttonStyle(Pressed())
        .contextMenu { TabMenu(tab: tab) }
        .overlay(alignment: .topTrailing) {
            if tab.kind == .normal {
                Button { model.close(tab) } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(.black.opacity(0.6), in: Circle())
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Закрыть «\(tab.title)»")
            }
        }
        .draggable(String(tab.id))
        .dropDestination(for: String.self) { items, _ in
            // Переставлять можно только внутри своей группы.
            guard let id = items.first.flatMap(Int.init), let space = model.space,
                  let moved = space.all.first(where: { $0.id == id }), moved.kind == tab.kind, id != tab.id,
                  let index = space.all.filter({ $0.kind == tab.kind }).firstIndex(where: { $0.id == tab.id }) else { return false }
            return model.run("move", ["tab": id, "space": space.id, "index": index])
        }
    }
}
