import Observation
import WebKit

/// Списки фильтров: скачивает, отдаёт ядру, компилирует в WebKit.
@MainActor @Observable
final class Shield {
    enum Group: String, CaseIterable, Identifiable {
        case ads, trackers, cookies

        var id: String { rawValue }

        var sources: [URL] {
            switch self {
            case .ads: [
                URL(string: "https://easylist.to/easylist/easylist.txt")!,
                URL(string: "https://easylist-downloads.adblockplus.org/ruadlist.txt")!,
            ]
            case .trackers: [URL(string: "https://easylist.to/easylist/easyprivacy.txt")!]
            case .cookies: [URL(string: "https://secure.fanboy.co.nz/fanboy-cookiemonster.txt")!]
            }
        }

        /// Как часто авторы списка просят его обновлять.
        var days: Double { self == .cookies ? 9 : 4 }

        /// Реклама хранилась под этими ключами до появления остальных списков.
        fileprivate var key: String { self == .ads ? "shield" : "shield.\(rawValue)" }
    }

    struct Pack {
        var rules = 0
        var updated: Date?
        fileprivate var lists: [WKContentRuleList] = []
    }

    private(set) var packs: [Group: Pack] = [:]
    /// Что включил человек. Рекламой управляет ядро, см. `BrowserModel.groups`.
    private(set) var chosen: Set<Group>
    private(set) var isUpdating = false
    private(set) var problem: String?

    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private var waiting: [Group] = []
    private let live: Bool

    /// Работает с первой секунды, пока полные списки не скачались.
    static let basic = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adnxs.com", "criteo.com", "taboola.com",
        "outbrain.com", "adfox.ru", "an.yandex.ru", "mc.yandex.ru", "google-analytics.com", "scorecardresearch.com",
    ].map { "||\($0)^$third-party" }.joined(separator: "\n")

    init(live: Bool) {
        self.live = live
        chosen = Set([Group.trackers, .cookies].filter { UserDefaults.standard.object(forKey: "\($0.key).on") as? Bool ?? true })
    }

    private static var store: WKContentRuleListStore { WKContentRuleListStore.default() }

    static func find(_ name: String) async -> WKContentRuleList? {
        await withCheckedContinuation { done in
            store.lookUpContentRuleList(forIdentifier: name) { list, _ in done.resume(returning: list) }
        }
    }

    /// `nil`, если WebKit правила не принял.
    static func build(_ name: String, _ json: String) async -> WKContentRuleList? {
        await withCheckedContinuation { done in
            store.compileContentRuleList(forIdentifier: name, encodedContentRuleList: json) { list, error in
                if let error { print("Список \(name) не собрался: \(error)") }
                done.resume(returning: list)
            }
        }
    }

    static func remove(_ name: String) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            store.removeContentRuleList(forIdentifier: name) { _ in done.resume() }
        }
    }

    func start(ads: Bool) {
        Task {
            for group in Group.allCases { await restore(group) }
            guard live else { return }
            // Обновление заметно грузит процессор. В режиме энергосбережения хватит и прежних списков.
            let saving = ProcessInfo.processInfo.isLowPowerModeEnabled
            await update(Group.allCases.filter { group in
                guard group == .ads ? ads : chosen.contains(group) else { return false }
                guard let updated = packs[group]?.updated else { return true }
                return !saving && updated.timeIntervalSinceNow < -group.days * 86_400
            })
        }
    }

    private func restore(_ group: Group) async {
        let settings = UserDefaults.standard
        var pack = Pack(rules: settings.integer(forKey: "\(group.key).rules"), updated: settings.object(forKey: "\(group.key).date") as? Date)
        for name in settings.stringArray(forKey: "\(group.key).names") ?? [] {
            if let list = await Self.find(name) { pack.lists.append(list) }
        }
        if pack.lists.isEmpty {
            pack = Pack()
            if group == .ads, let compiled = try? Core.compile(Self.basic), let text = compiled.chunks.first,
               let list = await Self.build("basic", text) {
                pack = Pack(rules: compiled.rules, lists: [list])
            }
        }
        packs[group] = pack
        if !pack.lists.isEmpty { changed() }
    }

    func choose(_ group: Group, _ on: Bool) {
        if on { chosen.insert(group) } else { chosen.remove(group) }
        UserDefaults.standard.set(on, forKey: "\(group.key).on")
        changed()
        if on, live, packs[group]?.updated == nil { Task { await update([group]) } }
    }

    /// Списки готовятся по одному, чтобы не занимать много памяти сразу.
    func update(_ groups: [Group]) async {
        waiting += groups.filter { !waiting.contains($0) }
        guard !isUpdating, !waiting.isEmpty else { return }
        isUpdating = true
        problem = nil
        while !waiting.isEmpty { await renew(waiting.removeFirst()) }
        isUpdating = false
    }

    private func renew(_ group: Group) async {
        do {
            var text = group == .ads ? Self.basic : ""
            for source in group.sources {
                let (data, response) = try await URLSession.traceless.data(from: source)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                text += "\n" + String(decoding: data, as: UTF8.self)
            }
            let input = text
            text = ""
            let compiled = try await Task.detached(priority: .utility) { try Core.compile(input) }.value
            let stamp = Int(Date().timeIntervalSince1970)
            var pack = Pack(rules: compiled.rules, updated: Date())
            var names: [String] = []
            for (index, chunk) in compiled.chunks.enumerated() {
                let name = "\(group.rawValue)-\(stamp)-\(index)"
                // Одна испорченная часть не должна оставить без защиты совсем.
                if let list = await Self.build(name, chunk) {
                    pack.lists.append(list)
                    names.append(name)
                }
            }
            guard !names.isEmpty else { throw URLError(.cannotDecodeContentData) }
            if names.count < compiled.chunks.count { problem = "Часть правил WebKit не принял" }
            let settings = UserDefaults.standard
            let old = settings.stringArray(forKey: "\(group.key).names") ?? []
            packs[group] = pack
            settings.set(names, forKey: "\(group.key).names")
            settings.set(pack.rules, forKey: "\(group.key).rules")
            settings.set(pack.updated, forKey: "\(group.key).date")
            changed()
            for name in old { await Self.remove(name) }
        } catch {
            problem = "Не удалось обновить списки: \(error.localizedDescription)"
        }
    }

    func apply(_ groups: Set<Group>, to content: WKUserContentController) {
        content.removeAllContentRuleLists()
        for group in groups {
            for list in packs[group]?.lists ?? [] { content.add(list) }
        }
    }
}
