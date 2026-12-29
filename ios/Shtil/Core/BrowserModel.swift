import Observation
import SwiftUI
import WebKit

enum Layer: Equatable {
    case side, deck
    /// `replacing`: ввод заменит страницу в этой вкладке, иначе откроется новая.
    case search(replacing: Int?)
}

enum SheetKind: Identifiable, Equatable {
    case page, settings, history, space(Int?), reader(Article)

    var id: String {
        switch self {
        case .page: "page"
        case .settings: "settings"
        case .history: "history"
        case .space(let id): "space-\(id ?? 0)"
        case .reader: "reader"
        }
    }
}

struct Toast: Equatable {
    let id = UUID()
    let text: String
    /// Сколько закрытых вкладок вернёт кнопка.
    var undo = 0
}

/// Связывает ядро, живые страницы и экран.
@MainActor @Observable
final class BrowserModel {
    private(set) var snapshot = Snapshot.empty
    private(set) var pages: [Int: Page] = [:]
    private(set) var shots: [Int: UIImage] = [:]
    var layer: Layer?
    var sheet: SheetKind?
    var toast: Toast?

    let shield: Shield
    let icons: IconStore

    private let core = Core()
    private let folder: URL
    @ObservationIgnored private var recent: [Int] = []
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// Живёт, пока открыта хотя бы одна приватная вкладка, и исчезает вместе с её cookies.
    @ObservationIgnored private var privateStore: WKWebsiteDataStore?

    /// Больше живых страниц iPhone держать не станет, остальные засыпают и возвращаются с историей.
    private let livePages = 6

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Shtil"), live: Bool = true) {
        self.folder = folder
        shield = Shield(live: live)
        icons = IconStore(live: live)
        try? FileManager.default.createDirectory(at: statesFolder, withIntermediateDirectories: true)
        run("view")
        if let data = try? Data(contentsOf: stateFile), let saved = try? JSONSerialization.jsonObject(with: data) {
            run("import", ["data": saved])
        }
        shield.changed = { [weak self] in self?.applyShield() }
        shield.start()
    }

    // MARK: Ядро

    private var stateFile: URL { folder.appending(path: "state.json") }
    private var statesFolder: URL { folder.appending(path: "tabs") }
    private func pageFile(_ id: Int) -> URL { statesFolder.appending(path: "\(id)") }

    @discardableResult
    func run(_ name: String, _ arguments: [String: Any] = [:]) -> Bool {
        reply(name, arguments, as: Ignored.self)?.ok ?? false
    }

    func ask<Payload: Decodable>(_ name: String, _ arguments: [String: Any] = [:], as type: Payload.Type) -> Payload? {
        reply(name, arguments, as: type)?.data
    }

    private func reply<Payload: Decodable>(_ name: String, _ arguments: [String: Any], as type: Payload.Type) -> Reply<Payload>? {
        guard let data = try? core.call(name, arguments),
              let reply = try? JSONDecoder().decode(Reply<Payload>.self, from: data) else {
            assertionFailure("Ядро ответило непонятно на \(name)")
            return nil
        }
        if let view = reply.view, view != snapshot {
            snapshot = view
            settle()
            scheduleSave()
        }
        if !reply.ok, let error = reply.error { toast = Toast(text: error) }
        return reply
    }

    /// После каждой перемены: лишние страницы убрать, открытую разбудить.
    private func settle() {
        let alive = Set(snapshot.spaces.flatMap(\.all).map(\.id))
        for id in Array(pages.keys) where !alive.contains(id) { forget(id) }
        shots = shots.filter { alive.contains($0.key) }
        if !snapshot.spaces.contains(where: { $0.isPrivate && !$0.all.isEmpty }) {
            privateStore = nil
        }
        if let tab = snapshot.active { wake(tab) }
    }

    private func scheduleSave() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        guard let data = try? core.call("export"),
              let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = reply["data"],
              let output = try? JSONSerialization.data(withJSONObject: state) else { return }
        try? output.write(to: stateFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        for page in pages.values { keepState(of: page) }
        let alive = Set(snapshot.spaces.filter { !$0.isPrivate }.flatMap(\.all).map { String($0.id) })
        let files = (try? FileManager.default.contentsOfDirectory(at: statesFolder, includingPropertiesForKeys: nil)) ?? []
        for file in files where !alive.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }

    // MARK: Пространства и вкладки

    var space: BrowserSpace? { snapshot.spaces.first { $0.id == snapshot.space } }
    var active: BrowserTab? { snapshot.active }
    var activePage: Page? { active.flatMap { pages[$0.id] } }

    func isPrivate(_ tab: Int) -> Bool {
        snapshot.spaces.contains { $0.isPrivate && $0.all.contains { $0.id == tab } }
    }

    /// Соседняя вкладка. `nil` справа от последней означает стартовый экран.
    func neighbour(_ step: Int) -> (exists: Bool, tab: BrowserTab?) {
        let tabs = space?.all ?? []
        guard let active, let index = tabs.firstIndex(where: { $0.id == active.id }) else {
            return step < 0 ? (!tabs.isEmpty, tabs.last) : (false, nil)
        }
        let next = index + step
        if tabs.indices.contains(next) { return (true, tabs[next]) }
        return (step > 0, nil)
    }

    func activate(_ tab: BrowserTab?) {
        if let tab { run("activate", ["tab": tab.id]) } else { run("start") }
    }

    func submit(_ text: String, replacing tab: Int?) {
        var arguments: [String: Any] = ["input": text]
        if let tab { arguments["tab"] = tab }
        guard run("go", arguments) else { return }
        if let tab, let link = active?.link { pages[tab]?.load(link) }
    }

    func choose(_ suggestion: Suggestion, replacing tab: Int?) {
        layer = nil
        if let open = suggestion.tab {
            run("activate", ["tab": open])
        } else {
            submit(suggestion.url.isEmpty ? suggestion.title : suggestion.url, replacing: tab)
        }
    }

    func suggest(_ text: String) -> [Suggestion] {
        if !text.trimmingCharacters(in: .whitespaces).isEmpty {
            return ask("suggest", ["text": text], as: [Suggestion].self) ?? []
        }
        return (space?.all ?? []).prefix(6).map { Suggestion(kind: .tab, title: $0.title, url: $0.url, tab: $0.id) }
    }

    func open(_ url: URL, background: Bool = false) {
        guard run("open", ["url": url.absoluteString, "background": background]) else { return }
        if background { toast = Toast(text: "Открыто в фоне") }
    }

    func close(_ tab: BrowserTab) {
        guard run("close", ["tab": tab.id]) else { return }
        if tab.kind == .normal {
            toast = Toast(text: "Вкладка закрыта", undo: space?.isPrivate == true ? 0 : 1)
        } else {
            // Закреплённая остаётся в списке, но страницу отпускает.
            forget(tab.id)
        }
    }

    func closeAll() {
        struct Closed: Decodable { let closed: Int }
        guard let count = ask("close_all", as: Closed.self)?.closed, count > 0 else { return }
        toast = Toast(text: "Закрыто вкладок: \(count)", undo: space?.isPrivate == true ? 0 : min(count, 100))
    }

    func keep(_ tab: BrowserTab, _ kind: TabKind) {
        run("keep", ["tab": tab.id, "kind": kind.rawValue])
    }

    func goHome(_ tab: BrowserTab) {
        guard run("home", ["tab": tab.id]), let link = snapshot.spaces.flatMap(\.all).first(where: { $0.id == tab.id })?.link else { return }
        if let page = pages[tab.id] {
            page.load(link)
        } else {
            try? FileManager.default.removeItem(at: pageFile(tab.id))
        }
    }

    func tidy(hours: Int) {
        guard hours > 0 else { return }
        struct Tidied: Decodable { let tidied: Int }
        if let count = ask("tidy", ["hours": hours], as: Tidied.self)?.tidied, count > 0 {
            toast = Toast(text: "Убрано старых вкладок: \(count)")
        }
    }

    // MARK: Живые страницы

    private func wake(_ tab: BrowserTab) {
        recent.removeAll { $0 == tab.id }
        recent.append(tab.id)
        if pages[tab.id] == nil, let link = tab.link {
            let hidden = isPrivate(tab.id)
            if hidden, privateStore == nil { privateStore = .nonPersistent() }
            let store = hidden ? privateStore : nil
            let page = Page(id: tab.id, store: store ?? .default(), model: self)
            pages[tab.id] = page
            let state = try? Data(contentsOf: pageFile(tab.id))
            page.start(link, state: hidden ? nil : state)
        }
        let sleepy = recent.filter { pages[$0] != nil }.dropLast(livePages)
        for id in sleepy {
            if let page = pages[id] { keepState(of: page) }
            pages[id] = nil
        }
    }

    private func forget(_ id: Int) {
        let page = pages.removeValue(forKey: id)
        page?.webView.stopLoading()
        recent.removeAll { $0 == id }
        try? FileManager.default.removeItem(at: pageFile(id))
    }

    private func keepState(of page: Page) {
        guard !isPrivate(page.id), let state = page.webView.interactionState as? Data else { return }
        try? state.write(to: pageFile(page.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func committed(_ page: Page, _ url: URL) {
        guard pages[page.id] === page, let scheme = url.scheme, ["http", "https"].contains(scheme) else { return }
        run("commit", ["tab": page.id, "url": url.absoluteString, "title": page.webView.title ?? ""])
    }

    func titled(_ page: Page, _ title: String) {
        guard pages[page.id] === page else { return }
        run("title", ["tab": page.id, "title": title])
    }

    func snap() {
        guard let page = activePage, page.webView.window != nil, page.webView.bounds.width > 0 else { return }
        page.webView.takeSnapshot(with: nil) { [weak self] image, _ in
            MainActor.assumeIsolated {
                if let image { self?.shots[page.id] = image }
            }
        }
    }

    // MARK: Защита

    func isTrusted(_ host: String) -> Bool { snapshot.trusted.contains(host) }

    /// Тот же вид хоста, что в ядре: без `www.`.
    static func host(of url: URL?) -> String {
        let host = url?.host()?.lowercased() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    func applyShield(to page: Page, for url: URL?) {
        shield.apply(to: page.content, on: snapshot.shield && !isTrusted(Self.host(of: url)))
    }

    private func applyShield() {
        for page in pages.values { applyShield(to: page, for: page.webView.url) }
    }

    func setShield(_ on: Bool) {
        run("shield", ["on": on])
        applyShield()
        activePage?.webView.reload()
    }

    func setTrusted(_ host: String, _ on: Bool) {
        run("trust", ["host": host, "on": on])
        applyShield()
        activePage?.webView.reload()
    }

    func clearData() async {
        run("clear_history")
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        icons.clear()
        toast = Toast(text: "История, cookies и кэш удалены")
    }
}
