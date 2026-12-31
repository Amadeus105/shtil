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

    struct Compiled {
        fileprivate struct Summary: Decodable {
            var rules = 0
            var skipped = 0
        }

        fileprivate var summary = Summary()
        fileprivate var parts: [Data] = []

        var rules: Int { summary.rules }
        var skipped: Int { summary.skipped }
        /// Списки занимают десятки мегабайт, поэтому в строку превращается только тот, что нужен сейчас.
        var chunks: LazyMapSequence<[Data], String> { parts.lazy.map { String(decoding: $0, as: UTF8.self) } }
    }

    /// Готовит списки фильтров для WebKit. Состояния не трогает, поэтому годится для фона.
    static func compile(_ lists: String, limit: Int = 30_000) throws -> Compiled {
        let input = Data(lists.utf8)
        guard !input.isEmpty else { return Compiled() }
        let output = input.withUnsafeBytes { bytes in
            take(shtil_compile(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, limit))
        }
        // Первая строка — сводка, дальше по списку на строку.
        var parts: [Data] = []
        var start = output.startIndex
        while start < output.endIndex {
            let end = output.range(of: Data([10]), in: start..<output.endIndex)?.lowerBound ?? output.endIndex
            parts.append(output[start..<end])
            start = min(end + 1, output.endIndex)
        }
        guard let first = parts.first else { return Compiled() }
        return Compiled(summary: try JSONDecoder().decode(Compiled.Summary.self, from: first), parts: Array(parts.dropFirst()))
    }

    private static func take(_ reply: UnsafeMutablePointer<UInt8>?) -> Data {
        guard let reply else { return Data() }
        var size = 0
        for index in 0..<4 { size |= Int(reply[index]) << (index * 8) }
        // Без копии: ответ бывает в десятки мегабайт.
        let length = size
        return Data(bytesNoCopy: reply + 4, count: length, deallocator: .custom { _, _ in shtil_dealloc(reply, length + 4) })
    }
}
