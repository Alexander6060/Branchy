import XCTest

@testable import Branchy

final class SoftwareUpdateTests: XCTestCase {
    func testPackagedUpdatePolicy() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let plist = try Data(contentsOf: root.appendingPathComponent("Scripts/Info.plist"))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
        XCTAssertEqual(
            info["SUFeedURL"] as? String,
            "https://raw.githubusercontent.com/Alexander6060/Branchy/main/appcast.xml")
        let publicKey = try XCTUnwrap(info["SUPublicEDKey"] as? String)
        XCTAssertEqual(Data(base64Encoded: publicKey)?.count, 32)
        for option in [
            "SUEnableAutomaticChecks", "SUAutomaticallyUpdate", "SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed",
        ] {
            XCTAssertEqual(info[option] as? Bool, true, option)
        }
        XCTAssertEqual(info["SUScheduledCheckInterval"] as? Int, 86400)
        XCTAssertEqual(info["SUSignedFeedFailureExpirationInterval"] as? Int, 0)
        XCTAssertEqual(info["SUEnableSystemProfiling"] as? Bool, false)
    }

    @MainActor
    private final class Replies {
        var count = 0

        func requestQuit(_ activity: GitActivity) {
            let deferred = activity.deferQuitIfBusy { self.count += 1 }
            XCTAssertTrue(deferred)
        }
    }

    @MainActor
    func testUpdateQuitWaitsForAllWritesAndRejectsNewOnes() async throws {
        let activity = GitActivity()
        let replies = Replies()
        XCTAssertFalse(activity.deferQuitIfBusy { XCTFail("No write in progress") })
        _ = try await activity.writing {
            _ = try await activity.writing {
                await replies.requestQuit(activity)
                return "done"
            }
            let count = await replies.count
            XCTAssertEqual(count, 0)
            do {
                _ = try await activity.writing { "unexpected" }
                XCTFail("Should not start another write after a deferred quit")
            } catch is BranchyError {}
            return "done"
        }
        XCTAssertEqual(replies.count, 1)
    }

    @MainActor
    func testFailedWriteAlsoFinishesPendingQuit() async throws {
        let activity = GitActivity()
        let replies = Replies()
        do {
            _ = try await activity.writing {
                await replies.requestQuit(activity)
                throw CancellationError()
            }
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(replies.count, 1)
    }
}
