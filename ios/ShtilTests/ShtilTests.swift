import WebKit
import XCTest
@testable import Shtil

/// Страницы и списки раздаёт сервер из облачной сборки: см. .github/workflows/ios.yml.
private let server = "http://localhost:8123"

@MainActor
final class ShtilTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = .temporaryDirectory.appending(path: UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func wait(_ what: String, seconds: Double = 20, until ready: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await ready() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Не дождались: \(what)")
    }

    func testCoreAnswers() {
        let model = BrowserModel(folder: folder, live: false)
        XCTAssertEqual(model.snapshot.spaces.map(\.name), ["Личное", "Работа", "Учёба"])
        XCTAssertEqual(model.suggest("нщгегиуюсщь").last?.title, "youtube.com")
        XCTAssertFalse(model.run("open", ["url": "javascript:alert(1)"]))
    }

    /// Если сигнатура разойдётся с WebKit, Swift промолчит, а метод просто не вызовется.
    func testWebKitSeesOurMethods() {
        let page = Page(id: 1, store: .nonPersistent(), model: nil)
        for name in [
            "webView:decidePolicyForNavigationAction:decisionHandler:",
            "webView:decidePolicyForNavigationResponse:decisionHandler:",
            "webView:didCommitNavigation:",
            "webView:didFinishNavigation:",
            "webView:didFailNavigation:withError:",
            "webView:didFailProvisionalNavigation:withError:",
            "webViewWebContentProcessDidTerminate:",
            "webView:navigationAction:didBecomeDownload:",
            "webView:navigationResponse:didBecomeDownload:",
            "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:",
            "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:",
            "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:",
            "webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:",
            "webView:contextMenuConfigurationForElement:completionHandler:",
            "webView:contextMenuForElement:willCommitWithAnimator:",
            "download:decideDestinationUsingResponse:suggestedFilename:completionHandler:",
            "downloadDidFinish:",
            "download:didFailWithError:resumeData:",
        ] {
            XCTAssertTrue(page.responds(to: Selector(name)), name)
        }
    }

    func testPageOpensAndSurvivesRestart() async throws {
        let model = BrowserModel(folder: folder, live: false)
        model.submit("localhost:8123/gory.html", replacing: nil)
        try await wait("заголовок") { model.active?.title == "Первый зимний маршрут" }
        model.save()
        let next = BrowserModel(folder: folder, live: false)
        XCTAssertEqual(next.active?.title, "Первый зимний маршрут")
        try await wait("страница после перезапуска") { next.activePage?.webView.title == "Первый зимний маршрут" }
        XCTAssertEqual(next.space?.tabs.count, 1)
    }

    func testPrivateTabsAreNotSaved() async throws {
        let model = BrowserModel(folder: folder, live: false)
        XCTAssertTrue(model.run("space_add", ["name": "Тайна", "icon": "mask", "hue": 300, "private": true]))
        model.submit("localhost:8123/ryukzak.html", replacing: nil)
        try await wait("приватная страница") { model.active?.title == "Рюкзак на один день" }
        XCTAssertFalse(try XCTUnwrap(model.activePage).webView.configuration.websiteDataStore.isPersistent)
        model.save()
        let saved = try String(contentsOf: folder.appending(path: "state.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains("ryukzak"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "tabs").path), [])
    }

    func testReaderFindsTheArticle() async throws {
        let model = BrowserModel(folder: folder, live: false)
        model.submit("localhost:8123/gory.html", replacing: nil)
        try await wait("страница") { model.activePage?.isLoading == false && model.active?.title == "Первый зимний маршрут" }
        let found = await model.activePage?.article()
        let article = try XCTUnwrap(found)
        XCTAssertEqual(article.title, "Первый зимний маршрут")
        XCTAssertEqual(article.blocks.first?.kind, .text)
        XCTAssertTrue(article.blocks.contains { $0.kind == .heading && $0.text == "Время разворота" })
    }

    /// Правило из ядра должно остановить настоящий запрос в WebKit.
    func testWebKitBlocksWhatTheCoreSays() async throws {
        let compiled = try Core.compile("||127.0.0.1^$script,third-party")
        let built = await Shield.build("test", try XCTUnwrap(compiled.chunks.first))
        let list = try XCTUnwrap(built)
        for (protected, expected) in [(false, true), (true, false)] {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            if protected { configuration.userContentController.add(list) }
            let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 500), configuration: configuration)
            web.load(URLRequest(url: URL(string: "\(server)/gory.html")!))
            try await wait("загрузка") { !web.isLoading && web.title == "Первый зимний маршрут" }
            let loaded = try await web.evaluateJavaScript("window.adLoaded === true") as? Bool
            XCTAssertEqual(loaded, expected, protected ? "реклама просочилась" : "проверочный скрипт не загрузился")
        }
    }

    /// WebKit отвергает весь список из-за одного плохого выражения, поэтому проверяем настоящие.
    func testRealListsCompile() async throws {
        for name in ["easylist", "ruadlist"] {
            let (data, response) = try await URLSession.shared.data(from: URL(string: "\(server)/lists/\(name).txt")!)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw XCTSkip("Список \(name) не скачался") }
            let compiled = try Core.compile(String(decoding: data, as: UTF8.self))
            XCTAssertGreaterThan(compiled.rules, 10_000)
            for (index, chunk) in compiled.chunks.enumerated() {
                let list = await Shield.build("\(name)-\(index)", chunk)
                XCTAssertNotNil(list, "\(name), часть \(index)")
                await Shield.remove("\(name)-\(index)")
            }
        }
    }
}
