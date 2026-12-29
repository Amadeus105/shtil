import Foundation
import ShtilCore

/// Мост к ядру на Rust: JSON туда, JSON обратно. Вызывать из одного потока.
final class Core {
    private let browser: OpaquePointer = shtil_new()

    deinit { shtil_free(browser) }

    func call(_ name: String, _ arguments: [String: Any] = [:]) throws -> Data {
        var request = arguments
        request["do"] = name
        request["now"] = Int(Date().timeIntervalSince1970 * 1000)
        let input = try JSONSerialization.data(withJSONObject: request)
        return input.withUnsafeBytes { bytes in
            Core.take(shtil_call(browser, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count))
        }
    }

    struct Compiled: Decodable {
        let rules: Int
        let skipped: Int
        let chunks: [String]
    }

    /// Готовит списки фильтров для WebKit. Состояния не трогает, поэтому годится для фона.
    static func compile(_ lists: String, limit: Int = 30_000) throws -> Compiled {
        let input = Data(lists.utf8)
        guard !input.isEmpty else { return Compiled(rules: 0, skipped: 0, chunks: []) }
        let output = input.withUnsafeBytes { bytes in
            take(shtil_compile(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, limit))
        }
        return try JSONDecoder().decode(Compiled.self, from: output)
    }

    private static func take(_ reply: UnsafeMutablePointer<UInt8>?) -> Data {
        guard let reply else { return Data() }
        var size = 0
        for index in 0..<4 { size |= Int(reply[index]) << (index * 8) }
        defer { shtil_dealloc(reply, size + 4) }
        return Data(bytes: reply + 4, count: size)
    }
}
