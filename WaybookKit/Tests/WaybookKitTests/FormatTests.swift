import XCTest
@testable import WaybookKit

final class FormatTests: XCTestCase {
    func testLogVersion() {
        XCTAssertEqual(WaybookFormat.logVersion, 1)
    }
}
