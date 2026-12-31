import Observation
import WebKit

/// Списки фильтров: скачивает, отдаёт ядру, компилирует в WebKit.
@MainActor @Observable
final class Shield {
    private(set) var rules = UserDefaults.standard.integer(forKey: "shield.rules")
    private(set) var updated = UserDefaults.standard.object(forKey: "shield.date") as? Date
    private(set) var isUpdating = false
    private(set) var problem: String?

    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private var lists: [WKContentRuleList] = []
    private let live: Bool

    static let sources = [
        URL(string: "https://easylist.to/easylist/easylist.txt")!,
        URL(string: "https://easylist-downloads.adblockplus.org/ruadlist.txt")!,
    ]
    /// Работает с первой секунды, пока полные списки не скачались.
    static let basic = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adnxs.com", "criteo.com", "taboola.com",
        "outbrain.com", "adfox.ru", "an.yandex.ru", "mc.yandex.ru", "google-analytics.com", "scorecardresearch.com",
    ].map { "||\($0)^$third-party" }.joined(separator: "\n")

    init(live: Bool) { self.live = live }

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

    func start() {
        Task {
            await restore()
            if live, lists.isEmpty || updated.map({ $0.timeIntervalSinceNow < -4 * 86_400 }) ?? true { await update() }
        }
    }

    private func restore() async {
        var found: [WKContentRuleList] = []
        for name in UserDefaults.standard.stringArray(forKey: "shield.names") ?? [] {
            if let list = await Self.find(name) { found.append(list) }
        }
        if found.isEmpty, let compiled = try? Core.compile(Self.basic), let text = compiled.chunks.first,
           let list = await Self.build("basic", text) {
            rules = compiled.rules
            found = [list]
            updated = nil
        }
        lists = found
        changed()
    }

    func update() async {
        guard !isUpdating else { return }
        isUpdating = true
        problem = nil
        defer { isUpdating = false }
        do {
            var text = Self.basic
            for source in Self.sources {
                let (data, response) = try await URLSession.traceless.data(from: source)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                text += "\n" + String(decoding: data, as: UTF8.self)
            }
            let input = text
            let compiled = try await Task.detached(priority: .utility) { try Core.compile(input) }.value
            let stamp = Int(Date().timeIntervalSince1970)
            var fresh: [WKContentRuleList] = []
            var names: [String] = []
            for (index, chunk) in compiled.chunks.enumerated() {
                let name = "list-\(stamp)-\(index)"
                // Одна испорченная часть не должна оставить без защиты совсем.
                if let list = await Self.build(name, chunk) {
                    fresh.append(list)
                    names.append(name)
                }
            }
            guard !fresh.isEmpty else { throw URLError(.cannotDecodeContentData) }
            if fresh.count < compiled.chunks.count { problem = "Часть правил WebKit не принял" }
            let old = UserDefaults.standard.stringArray(forKey: "shield.names") ?? []
            lists = fresh
            rules = compiled.rules
            updated = Date()
            UserDefaults.standard.set(names, forKey: "shield.names")
            UserDefaults.standard.set(rules, forKey: "shield.rules")
            UserDefaults.standard.set(updated, forKey: "shield.date")
            changed()
            for name in old { await Self.remove(name) }
        } catch {
            problem = "Не удалось обновить списки: \(error.localizedDescription)"
        }
    }

    func apply(to content: WKUserContentController, on: Bool) {
        content.removeAllContentRuleLists()
        guard on else { return }
        for list in lists { content.add(list) }
    }
}
