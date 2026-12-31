import XCTest
final class Touch: XCTestCase {
    func testTap() {
        for width in [375,320] {
            let app=XCUIApplication()
            app.launchEnvironment["WIDTH"]=String(width)
            app.launch()
            let download=app.buttons["workshop.download.42"]
            XCTAssertTrue(download.waitForExistence(timeout:5))
            XCTAssertGreaterThanOrEqual(download.frame.height,48)
            XCTAssertGreaterThanOrEqual(download.frame.width,CGFloat(width-54))
            print("download",width,download.frame)
            for (n,x) in [0.04,0.5,0.96].enumerated() {
                download.coordinate(withNormalizedOffset:CGVector(dx:x,dy:0.5)).tap()
                XCTAssertTrue(app.staticTexts["hits=\(n+1) opens=0"].waitForExistence(timeout:2))
            }
            let installed=app.buttons["workshop.installed.42"]
            XCTAssertTrue(installed.isHittable)
            installed.tap()
            XCTAssertTrue(app.staticTexts["hits=3 opens=1"].waitForExistence(timeout:2))
            app.terminate()
        }
    }
}
