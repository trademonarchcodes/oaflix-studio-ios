import XCTest
@testable import OAFLIXStudio

final class WalkthroughCoordinatorTests: XCTestCase {
    @MainActor func testAccountRoleUpdateAndReplay() {
        let suite = "walkthrough-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let steps: [WalkthroughStep] = [.init("one", "done")]
        let first = WalkthroughCoordinator(account: "a", role: "viewer", steps: steps, skippable: true, defaults: defaults)
        first.advance()
        XCTAssertEqual(first.current?.id, "one")
        first.record("done", step:"one")
        first.advance()
        XCTAssertNil(first.current)
        let updated = WalkthroughCoordinator(account:"a", role:"viewer", steps:steps + [.init("new", "done")], skippable:true, defaults:defaults)
        XCTAssertEqual(updated.current?.id, "new")
        let separate = WalkthroughCoordinator(account:"b", role:"viewer", steps:steps, skippable:true, defaults:defaults)
        XCTAssertEqual(separate.current?.id, "one")
        let otherRole = WalkthroughCoordinator(account:"a", role:"admin", steps:steps, skippable:true, defaults:defaults)
        XCTAssertEqual(otherRole.current?.id, "one")
        updated.replay()
        XCTAssertEqual(updated.current?.id, "one")
    }

    @MainActor func testOptionalPauseAndReadyEvidenceSurviveRestart() {
        let suite = "walkthrough-pause-"+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let steps=[WalkthroughStep("art","poster","backdrop"),WalkthroughStep("video","saved")]
        let guide=WalkthroughCoordinator(account:"a",role:"creator",steps:steps,skippable:true,defaults:defaults)
        guide.record("poster",step:"art");guide.pause();guide.advance()
        XCTAssertEqual(guide.current?.id,"art");XCTAssertTrue(guide.paused)
        let resumed=WalkthroughCoordinator(account:"a",role:"creator",steps:steps,skippable:true,defaults:defaults)
        XCTAssertTrue(resumed.paused);XCTAssertTrue(resumed.progress.hasEvidence("poster"))
        resumed.resume();resumed.record("backdrop",step:"art");XCTAssertTrue(resumed.complete)
        resumed.advance();XCTAssertEqual(resumed.current?.id,"video")
        resumed.skipStep();XCTAssertNil(resumed.current)
        resumed.retrySkipped();XCTAssertEqual(resumed.current?.id,"video")
        XCTAssertEqual(resumed.completedCount,1)
    }

    @MainActor func testMandatoryCannotSkipAndTransientEvidenceDoesNotSurviveRestart() {
        let suite = "walkthrough-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let steps = [WalkthroughStep("sample", "inspected", "saved")]
        let guide = WalkthroughCoordinator(account:"a", role:"analyst", steps:steps, skippable:false, defaults:defaults)
        guide.record("inspected", step:"sample")
        XCTAssertFalse(guide.complete)
        guide.skip()
        XCTAssertEqual(guide.current?.id, "sample")
        let resumed = WalkthroughCoordinator(account:"a", role:"analyst", steps:steps, skippable:false, defaults:defaults)
        resumed.record("saved", step:"sample")
        XCTAssertFalse(resumed.complete)
    }
}
