import Foundation
import NocCore
import XCTest

final class InterfacesTests: XCTestCase {
    func testPassiveSystemSnapshot() throws {
        let rows = try LocalInterfaces.read()
        if rows.isEmpty {
            if ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" {
                XCTFail("No active non-loopback interface on the macOS runner")
                return
            }
            throw XCTSkip("No active non-loopback interface available")
        }

        // Compare counts and predicates so failures cannot print local names.
        XCTAssertEqual(Set(rows.map(\.index)).count, rows.count)
        XCTAssertEqual(Set(rows.map(\.name)).count, rows.count)
        XCTAssertTrue(rows.allSatisfy { $0.index > 0 && !$0.name.isEmpty && $0.name != "lo0" })
        if rows.contains(where: { $0.name == "en0" }) {
            XCTAssertTrue(rows.first?.name == "en0")
        }
        // An idle interface can have zero counters. No traffic is generated here.
    }
}
