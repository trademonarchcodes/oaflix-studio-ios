import XCTest
@testable import OAFLIXStudio

final class DatabaseManagementTests: XCTestCase {
    func testDestinationValidation() {
        XCTAssertFalse(DatabaseManagementPolicy.validRef(DatabaseManagementPolicy.primaryRef))
        XCTAssertFalse(DatabaseManagementPolicy.validRef("https://example.com"))
        XCTAssertTrue(DatabaseManagementPolicy.validRef("abcdefghijklmnopqrst"))
        XCTAssertNil(DatabaseManagementPolicy.dashboard("https://example.com"))
    }
    func testUnknownCapacityAndBytes() throws {
        let data=Data("""
        {"database_bytes":18200000,"capacity_bytes":null,"content_bytes":2000000,"auth_bytes":1000000,"storage_metadata_bytes":400000,"other_bytes":14800000,"media_bytes":88500000,"media_unknown_objects":0,"measured_at":"2026-12-20T10:00:00Z","targets":[]}
        """.utf8)
        let snapshot=try JSONDecoder().decode(DatabaseStorageSnapshot.self,from:data)
        XCTAssertNil(snapshot.usage)
        XCTAssertEqual(DatabaseManagementPolicy.bytes(snapshot.database_bytes),"18.2 MB")
        XCTAssertTrue(snapshot.targets.isEmpty)
    }
}
