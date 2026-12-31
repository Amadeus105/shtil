import SwiftUI

struct SheetView: View {
    let kind: SheetKind

    var body: some View {
        switch kind {
        case .page: PageSheet().presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        case .settings: SettingsSheet()
        case .history: HistorySheet()
        case .space(let id): SpaceSheet(id: id).presentationDetents([.large])
        case .reader(let article): ReaderSheet(article: article)
        }
    }
}

struct PageSheet: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var reading = false

    var body: some View {
        ScrollView {
            if let tab = model.active, let page = model.activePage {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tab.title).font(.system(.title3, design: .rounded, weight: .bold)).lineLimit(3)
                        Text(tab.host).foregroundStyle(.secondary)
                    }
                    Toggle(isOn: Binding { model.isShielded(tab.host) } set: { model.setTrusted(tab.host, !$0) }) {
                        Text("Защита на этом сайте")
                    }
                    .disabled(model.groups.isEmpty)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                        tile("Режим чтения", "text.alignleft") { read(page) }.disabled(reading)
                        if let link = tab.link {
                            ShareLink(item: link) { label("Поделиться", "square.and.arrow.up") }.buttonStyle(Pressed())
                        }
                        tile("Найти на странице", "text.magnifyingglass") {
                            close { page.webView.findInteraction?.presentFindNavigator(showingReplace: false) }
                        }
                        tile("Обновить", "arrow.clockwise") { close { page.reload() } }
                        if page.canGoForward { tile("Вперёд", "chevron.right") { close { page.webView.goForward() } } }
                        tile(tab.kind == .normal ? "Закрепить" : "Открепить", tab.kind == .normal ? "pin" : "pin.slash") {
                            close { model.keep(tab, tab.kind == .normal ? .pinned : .normal) }
                        }
                        tile("Все вкладки", "square.on.square") { close { model.layer = .deck } }
                        tile("Новая вкладка", "plus") { close { model.layer = .search(replacing: nil) } }
                    }
                    Button(role: .destructive) { close { model.close(tab) } } label: {
                        label(tab.kind == .normal ? "Закрыть вкладку" : "Усыпить вкладку", "xmark").foregroundStyle(.red)
                    }
                    .buttonStyle(Pressed())
                }
                .padding(20)
            }
        }
        .foregroundStyle(.primary)
    }

    private func close(_ then: @escaping () -> Void) {
        dismiss()
        // Экран под листом должен успеть стать активным.
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            then()
        }
    }

    private func read(_ page: Page) {
        reading = true
        Task {
            let article = await page.article()
            reading = false
            if let article {
                close { model.sheet = .reader(article) }
            } else {
                close { model.toast = Toast(text: "Не нашёл здесь статью") }
            }
        }
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 24)
            Text(title).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func tile(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { label(title, symbol) }.buttonStyle(Pressed())
    }
}

struct SettingsSheet: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tidyHours") private var tidyHours = 0
    @State private var clearing = false

    private var packs: [Shield.Pack] { model.groups.compactMap { model.shield.packs[$0] } }

    private func toggle(_ title: String, _ group: Shield.Group) -> some View {
        Toggle(title, isOn: Binding { model.groups.contains(group) } set: { model.setShield(group, $0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    toggle("Блокировать рекламу", .ads)
                    toggle("Блокировать слежку", .trackers)
                    toggle("Скрывать окна про cookies", .cookies)
                    Button {
                        Task { await model.shield.update(Shield.Group.allCases.filter(model.groups.contains)) }
                    } label: {
                        HStack {
                            Text("Обновить списки")
                            Spacer()
                            if model.shield.isUpdating { ProgressView() }
                        }
                    }
                    .disabled(model.shield.isUpdating || model.groups.isEmpty)
                } header: {
                    Text("Защита")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Правил: \(packs.map(\.rules).reduce(0, +).formatted()). Списки EasyList, RU AdList, EasyPrivacy и Fanboy обновляются раз в несколько дней.")
                        Text("Если сайт сломался или не прокручивается, выключите защиту для него: «⋯» внизу экрана.")
                        if let date = packs.compactMap(\.updated).min() { Text("Обновлено \(date.formatted(date: .abbreviated, time: .shortened)).") }
                        if let problem = model.shield.problem { Text(problem).foregroundStyle(.red) }
                    }
                }
                Section {
                    Toggle("Запирать приватные вкладки", isOn: Binding { model.locksPrivate } set: { on in Task { await model.setLocksPrivate(on) } })
                } footer: {
                    Text("Когда вы выходите из Super, он переключается на обычные вкладки, а приватные запираются. Открыть их можно по Face ID или код-паролю iPhone. Если код-пароля нет, замок не работает.")
                }
                Section("Поиск") {
                    Picker("Поисковик", selection: Binding { model.snapshot.engine } set: { model.run("engine", ["engine": $0.rawValue]) }) {
                        ForEach(SearchEngine.allCases) { Text($0.name).tag($0) }
                    }
                }
                Section {
                    Picker("Убирать старые вкладки", selection: $tidyHours) {
                        Text("Никогда").tag(0)
                        Text("Через 12 часов").tag(12)
                        Text("Через сутки").tag(24)
                        Text("Через неделю").tag(168)
                    }
                } footer: {
                    Text("Закреплённые вкладки остаются всегда. Убранные можно вернуть из списка вкладок.")
                }
                Section {
                    Button("История") { model.sheet = .history }
                    Button("Удалить историю, cookies и кэш", role: .destructive) { clearing = true }
                }
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
            .confirmationDialog("На сайтах придётся войти заново. Вернуть удалённое нельзя.", isPresented: $clearing, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) { Task { await model.clearData() } }
            }
        }
    }
}

struct HistorySheet: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var visits: [Visit] = []

    var body: some View {
        NavigationStack {
            List(visits) { visit in
                Button {
                    dismiss()
                    model.layer = nil
                    if let url = URL(string: visit.url) { model.open(url) }
                } label: {
                    HStack(spacing: 12) {
                        SiteIcon(host: visit.host)
                        VStack(alignment: .leading) {
                            Text(visit.title).lineLimit(1)
                            Text("\(visit.host) · \(Date(timeIntervalSince1970: visit.last / 1000).formatted(.relative(presentation: .named)))")
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .overlay {
                if visits.isEmpty { ContentUnavailableView(query.isEmpty ? "История пуста" : "Ничего не нашлось", systemImage: "clock") }
            }
            .searchable(text: $query, prompt: "Искать в истории")
            .navigationTitle("История")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        .task(id: query) { visits = model.ask("history", ["text": query], as: [Visit].self) ?? [] }
    }
}

struct SpaceSheet: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: Int?
    @State private var name = ""
    @State private var hue = 285.0
    @State private var icon = "moon"
    @State private var hidden = false
    @State private var removing = false

    private let hues: [Double] = [200, 235, 285, 340, 20, 60, 110, 160]

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Название", text: $name) }
                Section("Цвет") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                        ForEach(hues, id: \.self) { value in
                            Button { hue = value } label: {
                                Circle().fill(Theme.swatch(value)).frame(width: 46, height: 46)
                                    .overlay { if hue == value { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(.white) } }
                            }
                            .buttonStyle(Pressed())
                            .accessibilityLabel("Цвет \(Int(value))")
                            .accessibilityAddTraits(hue == value ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("Значок") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                        ForEach(Glyph.all, id: \.self) { glyph in
                            Button { icon = glyph } label: {
                                Image(systemName: Glyph.symbol(glyph)).font(.title3).frame(width: 46, height: 46)
                                    .background(icon == glyph ? Theme.swatch(hue).opacity(0.35) : .clear, in: Circle())
                            }
                            .buttonStyle(Pressed())
                            .accessibilityLabel(Glyph.title(glyph))
                            .accessibilityAddTraits(icon == glyph ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }
                if id == nil {
                    Section {
                        Toggle("Приватное", isOn: $hidden)
                    } footer: {
                        Text("История, вкладки и cookies исчезнут, когда вы закроете вкладки или приложение. У каждой вкладки свои cookies, а вкладка, открытая по ссылке, продолжает сеанс прежней.")
                    }
                } else if model.snapshot.spaces.count > 1 {
                    Section { Button("Удалить пространство", role: .destructive) { removing = true } }
                }
            }
            .navigationTitle(id == nil ? "Новое пространство" : "Пространство")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(id == nil ? "Создать" : "Сохранить", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty && !hidden)
                }
            }
            .confirmationDialog("Вкладки пространства закроются.", isPresented: $removing, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let id, model.run("space_remove", ["space": id]) { dismiss() }
                }
            }
        }
        .onAppear {
            guard let space = model.snapshot.spaces.first(where: { $0.id == id }) else { return }
            (name, hue, icon, hidden) = (space.name, space.hue, space.icon, space.isPrivate)
        }
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Приватное" : name
        var arguments: [String: Any] = ["name": title, "icon": hidden && id == nil ? "mask" : icon, "hue": Int(hue)]
        if let id { arguments["space"] = id } else { arguments["private"] = hidden }
        if model.run(id == nil ? "space_add" : "space_edit", arguments) { dismiss() }
    }
}

struct ReaderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("readerSize") private var size = 19.0
    let article: Article

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Text(article.title).font(.system(size: size * 1.6, weight: .bold, design: .serif))
                    ForEach(Array(article.blocks.enumerated()), id: \.offset) { _, block in
                        switch block.kind {
                        case .heading: Text(block.text).font(.system(size: size * 1.2, weight: .bold, design: .serif)).padding(.top, 8)
                        case .text: Text(block.text)
                        case .item: HStack(alignment: .firstTextBaseline) { Text("•"); Text(block.text) }
                        case .code: Text(block.text).font(.system(size: size * 0.8, design: .monospaced))
                        }
                    }
                }
                .font(.system(size: size, design: .serif))
                .lineSpacing(size * 0.4)
                .textSelection(.enabled)
                .padding(24)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .toolbar {
                ToolbarItemGroup(placement: .cancellationAction) {
                    Button("Мельче", systemImage: "textformat.size.smaller") { size = max(15, size - 2) }
                    Button("Крупнее", systemImage: "textformat.size.larger") { size = min(31, size + 2) }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .foregroundStyle(.primary)
    }
}
