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
    /// У каждой приватной вкладки свои cookies. Они в памяти и исчезают вместе с вкладкой.
    @ObservationIgnored private var privateStores: [Int: WKWebsiteDataStore] = [:]
    /// Вкладка, открытая ссылкой из приватной, продолжает её сеанс: иначе вход на сайте терялся бы.
    @ObservationIgnored private var inherited: WKWebsiteDataStore?
    /// Файлы пишутся здесь по очереди, чтобы не задерживать экран.
    private let disk = DispatchQueue(label: "app.shtil.browser.disk", qos: .utility)

    /// Приватные вкладки заперты, пока владелец не подтвердит себя.
    private(set) var locked = false
    private(set) var locksPrivate = UserDefaults.standard.object(forKey: "lockPrivate") as? Bool ?? true
    private let owner: @MainActor (String) async -> Bool
    @ObservationIgnored private var asking = false

    /// Больше живых страниц iPhone держать не станет, остальные засыпают и возвращаются с историей.
    private let livePages = 6

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Shtil"), live: Bool = true,
         owner: @escaping @MainActor (String) async -> Bool = { await Owner.confirm($0) }) {
        self.folder = folder
        self.owner = owner
        shield = Shield(live: live)
        icons = IconStore(live: live)
        try? FileManager.default.createDirectory(at: statesFolder, withIntermediateDirectories: true)
        run("view")
        if let data = try? Data(contentsOf: stateFile), let saved = try? JSONSerialization.jsonObject(with: data) {
            run("import", ["data": saved])
        }
        if live {
            // Прежние версии качали значки через общий кэш, и список сайтов оставался там даже после очистки.
            URLCache.shared.removeAllCachedResponses()
            HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        }
        shield.changed = { [weak self] in self?.applyShield() }
        shield.start(ads: snapshot.shield)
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
            let old = snapshot
            snapshot = view
            settle(after: old)
            scheduleSave()
        }
        if !reply.ok, let error = reply.error { toast = Toast(text: error) }
        return reply
    }

    /// После каждой перемены: лишние страницы убрать, открытую разбудить.
    private func settle(after old: Snapshot) {
        let alive = Set(snapshot.spaces.flatMap(\.all).map(\.id))
        for id in Array(pages.keys) where !alive.contains(id) { forget(id) }
        if shots.keys.contains(where: { !alive.contains($0) }) { shots = shots.filter { alive.contains($0.key) } }
        let hidden = Set(snapshot.spaces.filter(\.isPrivate).flatMap(\.all).map(\.id))
        if let inherited {
            let known = Set(old.spaces.flatMap(\.all).map(\.id))
            for id in hidden.subtracting(known) { privateStores[id] = inherited }
        }
        privateStores = privateStores.filter { hidden.contains($0.key) }
        if locked, hidden.isEmpty { locked = false }
        if let tab = snapshot.active { wake(tab) }
    }

    private func scheduleSave() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.save(wait: false) }
        }
    }

    /// `wait`: дождаться записи. Нужно, когда приложение вот-вот усыпят.
    func save(wait: Bool = true) {
        guard let data = try? core.call("export"),
              let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = reply["data"],
              let output = try? JSONSerialization.data(withJSONObject: state) else { return }
        write(output, to: stateFile)
        for page in wait ? Array(pages.values) : [activePage].compactMap({ $0 }) { keepState(of: page) }
        let alive = Set(snapshot.spaces.filter { !$0.isPrivate }.flatMap(\.all).map { String($0.id) })
        let states = statesFolder
        disk.async {
            let files = (try? FileManager.default.contentsOfDirectory(at: states, includingPropertiesForKeys: nil)) ?? []
            for file in files where !alive.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
        }
        if wait { disk.sync {} }
    }

    private func write(_ data: Data, to file: URL) {
        disk.async { try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    private func erase(_ file: URL) {
        disk.async { try? FileManager.default.removeItem(at: file) }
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

    /// `page`: страница, на которой нажали ссылку.
    func open(_ url: URL, background: Bool = false, from page: Page? = nil) {
        if let page, isPrivate(page.id) { inherited = page.webView.configuration.websiteDataStore }
        defer { inherited = nil }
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
            erase(pageFile(tab.id))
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
            let page = Page(id: tab.id, store: hidden ? privateStore(of: tab.id) : .default(), model: self)
            pages[tab.id] = page
            let file = pageFile(tab.id)
            page.start(link, state: hidden ? nil : disk.sync { try? Data(contentsOf: file) })
        }
        let sleepy = recent.filter { pages[$0] != nil }.dropLast(livePages)
        for id in sleepy {
            if let page = pages[id] { keepState(of: page) }
            pages[id] = nil
        }
    }

    private func privateStore(of tab: Int) -> WKWebsiteDataStore {
        if let store = privateStores[tab] { return store }
        let store = WKWebsiteDataStore.nonPersistent()
        privateStores[tab] = store
        return store
    }

    private func forget(_ id: Int) {
        let page = pages.removeValue(forKey: id)
        page?.webView.stopLoading()
        recent.removeAll { $0 == id }
        privateStores[id] = nil
        erase(pageFile(id))
    }

    private func keepState(of page: Page) {
        guard !isPrivate(page.id), let state = page.webView.interactionState as? Data else { return }
        write(state, to: pageFile(page.id))
    }

    func committed(_ page: Page, _ url: URL) {
        guard pages[page.id] === page, let scheme = url.scheme, ["http", "https"].contains(scheme) else { return }
        run("commit", ["tab": page.id, "url": url.absoluteString, "title": page.webView.title ?? ""])
    }

    func titled(_ page: Page, _ title: String) {
        guard pages[page.id] === page else { return }
        run("title", ["tab": page.id, "title": title])
    }

    /// `retries`: WebKit иногда не отдаёт снимок, если страница только появилась на экране.
    func snap(retries: Int = 3) {
        guard let page = activePage, page.webView.window != nil, page.webView.bounds.width > 0 else { return }
        page.isStale = false
        // Снимок виден доли секунды или в уменьшенном виде, полный размер только занимал бы память.
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(value: Double(page.webView.bounds.width) * 2 / 3)
        page.webView.takeSnapshot(with: configuration) { [weak self] image, _ in
            MainActor.assumeIsolated {
                guard let self, self.pages[page.id] === page else { return }
                if let image {
                    self.shots[page.id] = image
                } else if retries > 0 {
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        if self.activePage === page { self.snap(retries: retries - 1) }
                    }
                }
            }
        }
    }

    /// iPhone не хватает памяти: снимки других вкладок можно сделать заново.
    func trim() {
        shots = shots.filter { $0.key == active?.id }
    }

    // MARK: Замок

    /// Открыто приватное пространство, но показывать его нельзя.
    var isLocked: Bool { locked && space?.isPrivate == true }

    /// Человек вышел из приложения: в следующий раз Super откроется не на приватных вкладках.
    func leave() {
        if locksPrivate, snapshot.spaces.contains(where: { $0.isPrivate && !$0.all.isEmpty }) { locked = true }
        guard space?.isPrivate == true else { return }
        Dialog.dismissAll()
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            sheet = nil
            layer = nil
            toast = nil
            leavePrivate()
        }
    }

    func unlock() async {
        guard locked, !asking else { return }
        asking = true
        defer { asking = false }
        if await owner("Открыть приватные вкладки") { locked = false }
    }

    func leavePrivate() {
        guard let home = snapshot.spaces.first(where: { !$0.isPrivate }) else { return }
        run("space_go", ["space": home.id])
    }

    /// Снять замок может только владелец.
    func setLocksPrivate(_ on: Bool) async {
        if !on {
            guard await owner("Больше не запирать приватные вкладки") else { return }
            locked = false
        }
        locksPrivate = on
        UserDefaults.standard.set(on, forKey: "lockPrivate")
    }

    // MARK: Защита

    func isTrusted(_ host: String) -> Bool { snapshot.trusted.contains(host) }

    /// Тот же вид хоста, что в ядре: без `www.`.
    static func host(of url: URL?) -> String {
        let host = url?.host()?.lowercased() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Что сейчас включено: реклама, слежка, окна про cookies.
    var groups: Set<Shield.Group> { snapshot.shield ? shield.chosen.union([.ads]) : shield.chosen }

    /// Работает ли защита на сайте.
    func isShielded(_ host: String) -> Bool { !groups.isEmpty && !isTrusted(host) }

    func applyShield(to content: WKUserContentController, for url: URL?) {
        shield.apply(isTrusted(Self.host(of: url)) ? [] : groups, to: content)
    }

    private func applyShield() {
        for page in pages.values { applyShield(to: page.content, for: page.webView.url) }
    }

    func setShield(_ group: Shield.Group, _ on: Bool) {
        if group == .ads { run("shield", ["on": on]) } else { shield.choose(group, on) }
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
        // Сразу на диск: если приложение закроют раньше, история вернулась бы.
        save(wait: false)
        toast = Toast(text: "История, cookies и кэш удалены")
    }
}
