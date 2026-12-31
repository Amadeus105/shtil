import Observation
import UIKit
import WebKit

extension URLSession {
    /// Ничего не пишет на диск: в общем кэше iOS остался бы список посещённых сайтов.
    static let traceless = URLSession(configuration: .ephemeral)
}

/// Значки сайтов: в памяти и в кэше на диске. Для приватных вкладок не вызывается.
@MainActor @Observable
final class IconStore {
    private var icons: [String: UIImage] = [:]
    @ObservationIgnored private var tried: Set<String> = []
    private let folder = URL.cachesDirectory.appending(path: "Icons")
    private let live: Bool

    init(live: Bool) {
        self.live = live
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files { icons[file.lastPathComponent] = UIImage(contentsOfFile: file.path) }
    }

    subscript(host: String) -> UIImage? { icons[host] }

    func clear() {
        icons = [:]
        tried = []
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func look(for host: String, in webView: WKWebView) {
        guard live, !host.isEmpty, icons[host] == nil, tried.insert(host).inserted else { return }
        let script = """
        const link = document.querySelector('link[rel="apple-touch-icon"], link[rel="apple-touch-icon-precomposed"]') || document.querySelector('link[rel~="icon"]:not([type="image/svg+xml"])');
        return link ? link.href : location.origin + '/favicon.ico';
        """
        Task {
            guard let text = try? await webView.callAsyncJavaScript(script, contentWorld: .defaultClient) as? String,
                  let url = URL(string: text), url.scheme == "https",
                  let (data, _) = try? await URLSession.traceless.data(from: url), data.count < 2_000_000,
                  let image = UIImage(data: data), image.size.width >= 16,
                  let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 96, height: 96)) else { return }
            icons[host] = small
            try? small.pngData()?.write(to: folder.appending(path: host))
        }
    }
}
