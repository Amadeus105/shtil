import XCTest

/// Проходит по экранам, как человек, и сохраняет снимки: в облаке это единственный способ увидеть приложение.
@MainActor
final class ScreensTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-clean", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
    }

    override func tearDown() async throws {
        if (testRun?.totalFailureCount ?? 0) > 0 { shoot("failure") }
    }

    private func shoot(_ name: String) {
        // Анимации должны закончиться.
        Thread.sleep(forTimeInterval: 0.8)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func open(_ address: String) {
        let field = app.textFields["query"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText(address + "\n")
    }

    func testWalk() {
        let address = app.buttons["address"]
        XCTAssertTrue(address.waitForExistence(timeout: 20))
        shoot("1-start")

        address.tap()
        open("localhost:8123/gory.html")
        XCTAssertTrue(app.webViews.staticTexts["Первый зимний маршрут"].waitForExistence(timeout: 20))
        shoot("2-page")

        app.buttons["more"].tap()
        XCTAssertTrue(app.buttons["Режим чтения"].waitForExistence(timeout: 5))
        shoot("3-actions")
        app.buttons["Новая вкладка"].tap()
        XCTAssertTrue(app.textFields["query"].waitForExistence(timeout: 5))
        shoot("4-search")
        open("localhost:8123/ryukzak.html")
        XCTAssertTrue(app.webViews.staticTexts["Рюкзак на один день"].waitForExistence(timeout: 20))

        // Свайп по адресу вправо возвращает предыдущую вкладку.
        address.swipeRight()
        XCTAssertTrue(app.webViews.staticTexts["Первый зимний маршрут"].waitForExistence(timeout: 10))

        app.buttons["side"].tap()
        XCTAssertTrue(app.staticTexts["Личное"].waitForExistence(timeout: 5))
        shoot("5-side")
        app.buttons["Работа"].tap()
        shoot("6-space")
        app.buttons["settings"].tap()
        XCTAssertTrue(app.switches["Блокировать слежку"].waitForExistence(timeout: 5))
        shoot("6-settings")
        app.buttons["Готово"].tap()
        app.buttons["Личное"].tap()
        app.buttons["cover"].tap()
        XCTAssertTrue(app.buttons["more"].waitForExistence(timeout: 5))

        let from = address.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -260)))
        XCTAssertTrue(app.buttons["Готово"].waitForExistence(timeout: 5))
        shoot("7-deck")
        app.buttons["Готово"].tap()

        app.webViews.links["Рюкзак на один день"].press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Открыть вкладкой"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        shoot("8-glance")
    }

    /// Долгое нажатие на ссылку должно срабатывать каждый раз, в том числе сразу после списка вкладок.
    func testGlanceIsReliable() {
        let address = app.buttons["address"]
        XCTAssertTrue(address.waitForExistence(timeout: 20))
        address.tap()
        open("localhost:8123/gory.html")
        let link = app.webViews.links["Рюкзак на один день"]
        // Этот тест бывает первым: только что включённый симулятор открывает страницу долго.
        XCTAssertTrue(link.waitForExistence(timeout: 60))
        let glance = app.buttons["Открыть вкладкой"]
        var missed: [String] = []

        func press(_ name: String) {
            link.press(forDuration: 1.2)
            if glance.waitForExistence(timeout: 6) {
                // Пока окно открывается, iOS касаний не принимает. Человек коснулся бы ещё раз.
                var closed = false
                for _ in 0..<3 where !closed {
                    Thread.sleep(forTimeInterval: 1)
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
                    closed = glance.waitForNonExistence(timeout: 6)
                }
                XCTAssertTrue(closed, "просмотр не закрылся: \(name)")
            } else {
                missed.append(name)
                shoot("missed-\(name)")
            }
        }

        for attempt in 1...2 {
            let from = address.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -260)))
            XCTAssertTrue(app.buttons["Готово"].waitForExistence(timeout: 5))
            app.buttons["Готово"].tap()
            press("deck-\(attempt)")
            Thread.sleep(forTimeInterval: 1.5)
            press("rest-\(attempt)")
        }
        XCTAssertEqual(missed, [], "нажатие потерялось")
    }

    /// Страница просто открыта, никто её не трогает: процессор должен отдыхать. Числа печатаются в журнал.
    private func measureRest() {
        let options = XCTMeasureOptions()
        options.iterationCount = 2
        measure(metrics: [XCTCPUMetric(application: app)], options: options) { Thread.sleep(forTimeInterval: 5) }
    }

    private func openPage() {
        XCTAssertTrue(app.buttons["address"].waitForExistence(timeout: 20))
        app.buttons["address"].tap()
        open("localhost:8123/gory.html")
        XCTAssertTrue(app.webViews.links["Рюкзак на один день"].waitForExistence(timeout: 20))
    }

    func testRestWithPage() {
        openPage()
        measureRest()
    }

    func testRestAfterGlance() {
        openPage()
        app.webViews.links["Рюкзак на один день"].press(forDuration: 1.2)
        let glance = app.buttons["Открыть вкладкой"]
        XCTAssertTrue(glance.waitForExistence(timeout: 10))
        for _ in 0..<3 where glance.exists {
            Thread.sleep(forTimeInterval: 1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
            _ = glance.waitForNonExistence(timeout: 6)
        }
        XCTAssertFalse(glance.exists)
        measureRest()
    }

    /// После выхода из приложения открываются обычные вкладки, а приватные ждут владельца.
    func testPrivateLock() {
        XCTAssertTrue(app.buttons["side"].waitForExistence(timeout: 20))
        app.buttons["side"].tap()
        app.buttons["Новое пространство"].tap()
        let hidden = app.switches["Приватное"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 5))
        for _ in 0..<3 where !hidden.isHittable { app.swipeUp() }
        hidden.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        app.buttons["Создать"].tap()
        XCTAssertTrue(app.buttons["cover"].waitForExistence(timeout: 5))
        app.buttons["cover"].tap()
        app.buttons["address"].tap()
        open("localhost:8123/gory.html")
        let title = app.webViews.staticTexts["Первый зимний маршрут"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        shoot("9-private")

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        XCTAssertTrue(app.staticTexts["Личное"].waitForExistence(timeout: 10))
        XCTAssertFalse(title.exists)
        shoot("a-returned")

        app.buttons["side"].tap()
        app.buttons["Приватное"].tap()
        XCTAssertTrue(app.staticTexts["Приватные вкладки заперты"].waitForExistence(timeout: 10))
        XCTAssertFalse(title.exists)
        shoot("b-locked")
        app.buttons["Открыть"].tap()
        XCTAssertFalse(title.waitForExistence(timeout: 2))

        app.buttons["К обычным вкладкам"].tap()
        XCTAssertTrue(app.buttons["address"].waitForExistence(timeout: 5))
        XCTAssertFalse(title.exists)
    }
}
