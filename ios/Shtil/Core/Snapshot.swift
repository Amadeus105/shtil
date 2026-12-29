import Foundation

enum TabKind: String, Decodable {
    case essential, pinned, normal
}

struct BrowserTab: Decodable, Identifiable, Equatable {
    let id: Int
    let kind: TabKind
    let title: String
    let url: String
    let host: String
    /// Закреплённая вкладка ушла со своего адреса.
    let away: Bool

    var link: URL? { URL(string: url) }
}

struct BrowserSpace: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let icon: String
    let hue: Double
    let isPrivate: Bool
    let active: Int?
    let essentials: [BrowserTab]
    let pinned: [BrowserTab]
    let tabs: [BrowserTab]

    enum CodingKeys: String, CodingKey {
        case id, name, icon, hue, active, essentials, pinned, tabs
        case isPrivate = "private"
    }

    /// Порядок, в котором вкладки листаются.
    var all: [BrowserTab] { essentials + pinned + tabs }
}

enum SearchEngine: String, Decodable, CaseIterable, Identifiable {
    case duckduckgo, google, yandex

    var id: String { rawValue }
    var name: String {
        switch self {
        case .duckduckgo: "DuckDuckGo"
        case .google: "Google"
        case .yandex: "Яндекс"
        }
    }
}

struct ClosedTab: Decodable, Equatable {
    let title: String
    let host: String
}

struct Snapshot: Decodable, Equatable {
    let space: Int
    let spaces: [BrowserSpace]
    let active: BrowserTab?
    let closed: [ClosedTab]
    let engine: SearchEngine
    let shield: Bool
    let trusted: [String]

    static let empty = Snapshot(space: 0, spaces: [], active: nil, closed: [], engine: .duckduckgo, shield: true, trusted: [])
}

struct Suggestion: Decodable, Equatable {
    enum Kind: String, Decodable { case open, search, tab, history }

    let kind: Kind
    let title: String
    let url: String
    let tab: Int?
}

struct Visit: Decodable, Equatable, Identifiable {
    let title: String
    let url: String
    let host: String
    let last: Double

    var id: String { url }
}

struct Reply<Payload: Decodable>: Decodable {
    let ok: Bool
    let data: Payload?
    let error: String?
    let view: Snapshot?
}

/// Ответ, содержимое которого не нужно.
struct Ignored: Decodable {
    init(from decoder: Decoder) throws {}
}
