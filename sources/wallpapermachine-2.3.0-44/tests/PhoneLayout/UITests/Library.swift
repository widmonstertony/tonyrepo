import XCTest

final class Library: XCTestCase {
    func testInspect() {
        let app = XCUIApplication()
        app.launchEnvironment["LIBRARY"]="1"
        app.launch()
        let current = app.buttons["library.current"]
        XCTAssertTrue(current.waitForExistence(timeout: 8))
        let favorite = app.buttons["library.favorite.0"]
        XCTAssertTrue(favorite.isHittable)
        XCTAssertGreaterThanOrEqual(favorite.frame.width, 44)
        favorite.tap()
        XCTAssertTrue(app.buttons["library.current"].exists)
        XCTAssertEqual(favorite.label, "取消本地收藏")
        let entry = app.buttons["library.open.0"]
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        let full = app.buttons["wallpaper.fullscreen"]
        XCTAssertTrue(full.waitForExistence(timeout: 4))
        full.tap()
        let exit = app.buttons["wallpaper.exitFullscreen"]
        XCTAssertTrue(exit.waitForExistence(timeout: 4))
        exit.tap()
        let target = app.buttons["wallpaper.destination"]
        XCTAssertTrue(target.waitForExistence(timeout: 4))
        target.tap()
        let lock = app.buttons["wallpaper.lock"]
        XCTAssertTrue(lock.waitForExistence(timeout: 4))
        lock.tap()
        XCTAssertTrue(target.label.contains("仅锁屏"))
        XCTAssertFalse(app.staticTexts["wallpaper.result"].exists)
        let apply = app.buttons["wallpaper.apply"]
        XCTAssertGreaterThanOrEqual(apply.frame.height,48)
        apply.tap()
        XCTAssertTrue(app.staticTexts["wallpaper.result"].waitForExistence(timeout: 2))
        app.terminate()
    }
}
