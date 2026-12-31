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

    private func cookies(_ page: Page?) async throws -> String? {
        try await page?.webView.evaluateJavaScript("document.cookie") as? String
    }

    func testPrivateTabsDoNotShareCookies() async throws {
        let model = BrowserModel(folder: folder, live: false)
        XCTAssertTrue(model.run("space_add", ["name": "Тайна", "icon": "mask", "hue": 300, "private": true]))
        let ready = { model.activePage?.isLoading == false && model.active?.title == "Рюкзак на один день" }

        model.submit("localhost:8123/ryukzak.html", replacing: nil)
        try await wait("первая вкладка", until: ready)
        let first = try XCTUnwrap(model.activePage)
        _ = try await first.webView.evaluateJavaScript("document.cookie = 'who=first'; true")
        let own = try await cookies(first)
        XCTAssertEqual(own, "who=first")

        model.submit("localhost:8123/ryukzak.html?2", replacing: nil)
        try await wait("вторая вкладка", until: ready)
        XCTAssertFalse(model.activePage === first)
        let other = try await cookies(model.activePage)
        XCTAssertEqual(other, "", "вкладки видят cookies друг друга")

        // Ссылка из первой вкладки продолжает её сеанс, иначе вход на сайте терялся бы.
        model.open(try XCTUnwrap(URL(string: "\(server)/ryukzak.html?3")), from: first)
        try await wait("вкладка по ссылке", until: ready)
        XCTAssertFalse(model.activePage === first)
        let inherited = try await cookies(model.activePage)
        XCTAssertEqual(inherited, "who=first")
    }

    func testPrivateTabsLock() async throws {
        UserDefaults.standard.removeObject(forKey: "lockPrivate")
        defer { UserDefaults.standard.removeObject(forKey: "lockPrivate") }
        var isOwner = false
        let model = BrowserModel(folder: folder, live: false, owner: { _ in isOwner })
        model.submit("localhost:8123/gory.html", replacing: nil)
        model.leave()
        XCTAssertFalse(model.locked, "обычные вкладки не запираются")

        XCTAssertTrue(model.run("space_add", ["name": "Тайна", "icon": "mask", "hue": 300, "private": true]))
        model.submit("localhost:8123/ryukzak.html", replacing: nil)
        model.layer = .deck
        model.sheet = .page
        let hidden = try XCTUnwrap(model.space?.id)
        model.leave()
        XCTAssertEqual(model.space?.name, "Личное", "после выхода должны открыться обычные вкладки")
        XCTAssertEqual(model.active?.host, "localhost")
        XCTAssertTrue(model.locked)
        XCTAssertNil(model.layer)
        XCTAssertNil(model.sheet)

        model.run("space_go", ["space": hidden])
        XCTAssertTrue(model.isLocked)

        await model.unlock()
        XCTAssertTrue(model.isLocked, "чужой не должен войти")
        await model.setLocksPrivate(false)
        XCTAssertTrue(model.locksPrivate, "чужой не должен снять замок")

        model.leavePrivate()
        XCTAssertFalse(model.isLocked)
        XCTAssertTrue(model.locked)
        XCTAssertEqual(model.space?.isPrivate, false)

        model.run("space_go", ["space": hidden])
        XCTAssertTrue(model.isLocked)
        isOwner = true
        await model.unlock()
        XCTAssertFalse(model.isLocked)
        XCTAssertEqual(model.space?.isPrivate, true)

        // Замок выключен, но уводить с приватных вкладок всё равно надо.
        await model.setLocksPrivate(false)
        model.leave()
        XCTAssertFalse(model.locked)
        XCTAssertEqual(model.space?.name, "Личное")
    }

    /// Строка адреса обязана показывать сайт открытой страницы, каким бы странным ни было его имя.
    func testAddressCannotBeFaked() async throws {
        let model = BrowserModel(folder: folder, live: false)
        model.submit("localhost:8123/gory.html", replacing: nil)
        try await wait("страница") { model.active?.title == "Первый зимний маршрут" }
        let page = try XCTUnwrap(model.activePage)
        XCTAssertEqual(page.site, "localhost")
        XCTAssertFalse(page.isSecure)

        let fake = try XCTUnwrap(URL(string: "https://log_in.evil.example/"))
        page.webView.loadSimulatedRequest(URLRequest(url: fake), responseHTML: "<title>Вход в банк</title><p>Пароль</p>")
        try await wait("подделка") { model.active?.title == "Вход в банк" }
        XCTAssertEqual(page.site, "log_in.evil.example")
        XCTAssertEqual(model.active?.host, "log_in.evil.example")
        XCTAssertTrue(page.isSecure)

        // Человек ввёл другой адрес, но страница ещё прежняя.
        model.run("go", ["input": "bank.example", "tab": page.id])
        XCTAssertEqual(page.site, "log_in.evil.example")
    }

    /// Фоновая приватная вкладка не должна открывать ссылки в обычном пространстве.
    func testHiddenPageCannotOpenTabs() async throws {
        let model = BrowserModel(folder: folder, live: false)
        XCTAssertTrue(model.run("space_add", ["name": "Тайна", "icon": "mask", "hue": 300, "private": true]))
        model.submit("localhost:8123/ryukzak.html", replacing: nil)
        try await wait("страница") { model.activePage?.isLoading == false && model.active?.title == "Рюкзак на один день" }
        let web = try XCTUnwrap(model.activePage).webView
        web.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let count = { model.snapshot.spaces.flatMap(\.all).count }

        _ = try await web.evaluateJavaScript("window.open('/gory.html'); true")
        try await wait("вкладка с экрана открывается") { count() == 2 }
        model.leave()
        _ = try await web.evaluateJavaScript("window.open('/gory.html'); true")
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(count(), 2)
        XCTAssertEqual(model.space?.all.count, 0)
    }

    func testDangerousSitesAreReported() {
        XCTAssertTrue(Page.configuration(.nonPersistent()).preferences.isFraudulentWebsiteWarningEnabled)
    }

    /// Снимок сразу после загрузки не должен быть пустым: он виден в списке вкладок и при свайпе.
    func testShotIsNotBlank() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        let model = BrowserModel(folder: folder, live: false)
        for attempt in 1...5 {
            model.submit("localhost:8123/ryukzak.html?\(attempt)", replacing: nil)
            let tab = try XCTUnwrap(model.active?.id)
            let web = try XCTUnwrap(model.activePage).webView
            window.addSubview(web)
            try await wait("снимок \(attempt)") { model.shots[tab] != nil }
            let shot = try XCTUnwrap(model.shots[tab]?.cgImage)
            // Шапка страницы тёмно-зелёная, #33564f.
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let corner = try XCTUnwrap(shot.cropping(to: CGRect(x: 8, y: 8, width: 4, height: 4)))
            context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertLessThan(pixel[0], 120, "снимок \(attempt) пустой: \(pixel)")
            XCTAssertGreaterThan(pixel[3], 200, "снимок \(attempt) прозрачный: \(pixel)")
            web.removeFromSuperview()
        }
    }

    /// Панель меняет высоту карточки много раз подряд, а страница должна пересчитаться один раз.
    func testPageResizesOnce() async throws {
        let web = WKWebView(frame: .zero)
        let holder = WebContainer.Holder(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        holder.hold(web)
        holder.layoutIfNeeded()
        XCTAssertEqual(web.frame.height, 600)
        var heights: Set<CGFloat> = []
        for height in stride(from: 602.0, through: 628, by: 2) {
            holder.frame.size.height = height
            holder.layoutIfNeeded()
            heights.insert(web.frame.height)
        }
        XCTAssertEqual(heights.count, 1)
        XCTAssertGreaterThanOrEqual(web.frame.height, 628)
        try await wait("точный размер") { web.frame.height == 628 }
        holder.frame.size.height = 600
        holder.layoutIfNeeded()
        XCTAssertEqual(web.frame.height, 628)
        try await wait("уменьшение") { web.frame.height == 600 }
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
