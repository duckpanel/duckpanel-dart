import XCTest

/// Real taps on the fixture app for the device proofs. `tool/ios.sh` runs one
/// test at a time and checks what the collector received.
final class RunnerTests: XCTestCase {
  let app = XCUIApplication()

  private func control(_ id: String) -> XCUIElement {
    let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
    XCTAssertTrue(element.waitForExistence(timeout: 60), "\(id) not found")
    return element
  }

  /// Taps the control's centre [count] times, then leaves the burst time to end.
  private func taps(_ id: String, _ count: Int, pause: TimeInterval = 0) {
    let point = control(id).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    for _ in 0..<count {
      point.tap()
      if pause > 0 { Thread.sleep(forTimeInterval: pause) }
    }
    Thread.sleep(forTimeInterval: 4)
  }

  func testRageClicks() {
    app.launch()
    taps("pay", 5)
    taps("plain", 5)
    taps("hidden", 5)
    taps("pay", 3, pause: 1.3)
    taps("field", 5)
    Thread.sleep(forTimeInterval: 6)
  }

  /// Tells the script (through the DP_MARKER file) to kill the app, then waits.
  func testCrash() {
    app.launch()
    control("crash_sync").tap()
    control("crash_async").tap()
    Thread.sleep(forTimeInterval: 2)
    if let marker = ProcessInfo.processInfo.environment["DP_MARKER"] {
      FileManager.default.createFile(atPath: marker, contents: nil)
    }
    Thread.sleep(forTimeInterval: 30)
  }

  func testNextLaunch() {
    app.launch()
    taps("pay", 5)
    taps("plain", 5)
    Thread.sleep(forTimeInterval: 6)
  }
}
