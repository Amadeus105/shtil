import SwiftUI

struct SideView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.theme) private var theme

    private var selected: Binding<Int> {
        Binding { model.snapshot.space } set: { if model.layer == .side { model.run("space_go", ["space": $0]) } }
    }

    var body: some View {
        VStack(spacing: 4) {
            Button { model.layer = .search(replacing: nil) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                    Text("Поиск или адрес")
                    Spacer()
                }
                .foregroundStyle(theme.soft)
                .padding(.horizontal, 16)
                .frame(height: 48)
                .background(theme.glass, in: Capsule())
            }
            .buttonStyle(Pressed())
            .padding(.horizontal, 14)
            .padding(.top, 8)
            TabView(selection: selected) {
                ForEach(model.snapshot.spaces) { space in
                    Group {
                        if space.isPrivate, model.locked {
                            Label("Заперто", systemImage: "lock.fill").foregroundStyle(theme.soft)
                        } else {
                            SpaceList(space: space)
                        }
                    }
                    .tag(space.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            switcher
        }
    }

    private var switcher: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(model.snapshot.spaces) { space in
                        RoundButton(symbol: Glyph.symbol(space.icon), title: space.name) {
                            withAnimation(.calm) { _ = model.run("space_go", ["space": space.id]) }
                        }
                        .foregroundStyle(space.id == model.snapshot.space ? theme.ink : theme.soft)
                        .background(space.id == model.snapshot.space ? theme.press : .clear, in: Circle())
                    }
                    RoundButton(symbol: "plus", title: "Новое пространство") { model.sheet = .space(nil) }
                        .foregroundStyle(theme.soft)
                }
            }
            .scrollIndicators(.hidden)
            RoundButton(symbol: "slider.horizontal.3", title: "Настройки") { model.sheet = .settings }
                .foregroundStyle(theme.soft)
                .accessibilityIdentifier("settings")
        }
        .padding(.horizontal, 12)
    }
}

struct SpaceList: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.theme) private var theme
    let space: BrowserSpace

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(space.name).font(.system(.title2, design: .rounded, weight: .bold))
                    Spacer()
                    RoundButton(symbol: "pencil", title: "Настроить пространство") { model.sheet = .space(space.id) }
                }
                .padding(.leading, 8)
                if !space.essentials.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(space.essentials) { tab in
                            Button { pick(tab) } label: {
                                SiteIcon(host: tab.host)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 58)
                                    .background(tab.id == space.active ? theme.press : theme.glass, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                            .buttonStyle(Pressed())
                            .accessibilityLabel(tab.title)
                            .contextMenu { TabMenu(tab: tab) }
                        }
                    }
                    .padding(.bottom, 8)
                }
                ForEach(space.pinned) { row($0) }
                HStack {
                    Text("Вкладки").font(.subheadline.weight(.semibold)).foregroundStyle(theme.soft)
                    Spacer()
                    if space.tabs.count > 1 {
                        Button("Закрыть все") { model.closeAll() }.font(.subheadline.weight(.semibold))
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 44)
                ForEach(space.tabs) { row($0) }
                if space.tabs.isEmpty {
                    Text("Здесь пока тихо.").foregroundStyle(theme.soft).padding(.horizontal, 8)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
    }

    private func pick(_ tab: BrowserTab) {
        model.activate(tab)
        model.layer = nil
    }

    private func row(_ tab: BrowserTab) -> some View {
        HStack(spacing: 0) {
            Button { pick(tab) } label: {
                HStack(spacing: 12) {
                    SiteIcon(host: tab.host)
                    Text(tab.title).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8)
                .frame(height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(Pressed())
            if tab.kind == .normal {
                RoundButton(symbol: "xmark", title: "Закрыть «\(tab.title)»") { model.close(tab) }.foregroundStyle(theme.soft)
            } else if tab.away {
                RoundButton(symbol: "arrow.uturn.backward", title: "Вернуть на закреплённый адрес") { model.goHome(tab) }.foregroundStyle(theme.soft)
            }
        }
        .background(tab.id == space.active ? theme.press : .clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu { TabMenu(tab: tab) }
    }
}

/// Действия с вкладкой по долгому нажатию.
struct TabMenu: View {
    @Environment(BrowserModel.self) private var model
    let tab: BrowserTab

    var body: some View {
        let home = model.snapshot.spaces.first { $0.id == model.snapshot.space }
        if tab.kind == .normal {
            Button("Закрепить", systemImage: "pin") { model.keep(tab, .pinned) }
        } else {
            Button("Открепить", systemImage: "pin.slash") { model.keep(tab, .normal) }
        }
        if tab.kind != .essential {
            if home?.isPrivate != true {
                Button("Показать во всех пространствах", systemImage: "star") { model.keep(tab, .essential) }
            }
            let others = model.snapshot.spaces.filter { $0.id != home?.id && $0.isPrivate == home?.isPrivate }
            if !others.isEmpty {
                Menu("Перенести", systemImage: "arrow.right") {
                    ForEach(others) { space in
                        Button(space.name, systemImage: Glyph.symbol(space.icon)) {
                            model.run("move", ["tab": tab.id, "space": space.id])
                        }
                    }
                }
            }
        }
        if let link = tab.link { ShareLink(item: link) }
        Button(tab.kind == .normal ? "Закрыть" : "Усыпить", systemImage: "xmark", role: .destructive) { model.close(tab) }
    }
}
