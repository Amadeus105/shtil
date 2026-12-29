import SwiftUI

/// Строка внизу, у клавиатуры, а лучшие подсказки ближе всего к пальцу.
struct SearchView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.theme) private var theme
    let replacing: Int?
    @State private var text = ""
    /// Адрес, с которым строка открылась. Пока его не тронули, показываем вкладки.
    @State private var original = ""
    @State private var hints: [Suggestion] = []
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(hints.enumerated().reversed()), id: \.offset) { index, hint in
                        row(hint, first: index == 0 && text != original)
                    }
                }
                .padding(.horizontal, 10)
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.never)
            HStack(spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.soft)
                    TextField("Поиск или адрес", text: $text)
                        .focused($focused)
                        .keyboardType(.webSearch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(submit)
                        .accessibilityIdentifier("query")
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(theme.soft).frame(width: 32, height: 44) }
                            .accessibilityLabel("Очистить")
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .frame(height: 48)
                .background(theme.press, in: Capsule())
                Button("Отмена") { model.layer = nil }.fontWeight(.semibold).frame(height: 44).padding(.horizontal, 6)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .background { theme.background.ignoresSafeArea() }
        .onAppear {
            if let tab = model.active, tab.id == replacing {
                original = tab.url
                text = tab.url
            }
            hints = model.suggest("")
            focused = true
        }
        .onChange(of: text) { _, now in hints = model.suggest(now == original ? "" : now) }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            (note.object as? UITextField)?.selectAll(nil)
        }
    }

    private func submit() {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        model.layer = nil
        if !query.isEmpty { model.submit(query, replacing: replacing) }
    }

    private func row(_ hint: Suggestion, first: Bool) -> some View {
        let host = BrowserModel.host(of: URL(string: hint.url))
        return Button { model.choose(hint, replacing: replacing) } label: {
            HStack(spacing: 12) {
                switch hint.kind {
                case .search: Image(systemName: "magnifyingglass").frame(width: 32)
                case .open: Image(systemName: "arrow.up.right").frame(width: 32)
                case .tab, .history: SiteIcon(host: host)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(hint.title).fontWeight(.semibold).lineLimit(1)
                    Text(note(hint, host)).font(.subheadline).foregroundStyle(theme.soft).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 56)
            .background(first ? theme.glass : .clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(Pressed())
    }

    private func note(_ hint: Suggestion, _ host: String) -> String {
        switch hint.kind {
        case .search: "Искать в \(model.snapshot.engine.name)"
        case .open: "Открыть адрес"
        case .tab: "Перейти на вкладку · \(host)"
        case .history: host
        }
    }
}
