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
}
