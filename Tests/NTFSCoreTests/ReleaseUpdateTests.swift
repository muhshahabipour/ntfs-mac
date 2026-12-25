import Foundation
import Testing
@testable import NTFSCore

@Suite struct ReleaseUpdateTests {
    private func release(_ tag: String, draft: Bool = false, prerelease: Bool = false,
                         asset: String? = nil, state: String = "uploaded") throws -> Data {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return try JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "draft": draft, "prerelease": prerelease,
            "html_url": "https://example.invalid/untrusted", "assets": [[
                "name": asset ?? "NTFS-\(version).dmg", "state": state,
                "browser_download_url": "https://example.invalid/untrusted.dmg"
            ]]
        ])
    }

    @Test func transportChecksOnlyOfficialEndpointAndParsesStatus() async throws {
        let response = String(decoding: try release("v0.1.3"), as: UTF8.self) + "\n200"
        let runner = FakeProcessRunner(results: [ProcessResult(status: 0, stdout: response)])
        let update = try await ReleaseUpdateChecker.check(currentVersion: "0.1.2", runner: runner)
        #expect(update?.version == "0.1.3")
        #expect(runner.calls.count == 1)
        #expect(runner.calls.first?.executable == "/usr/bin/curl")
        #expect(runner.calls.first?.arguments.first == "-q")
        #expect(runner.calls.first?.arguments.last == "https://api.github.com/repos/muhshahabipour/ntfs-mac/releases/latest")
    }

    @Test func transportErrorAndMalformedStatusAreNotUpToDate() async throws {
        let data = String(decoding: try release("v0.1.3"), as: UTF8.self)
        for response in [ProcessResult(status: 28, stdout: data + "\n200"), ProcessResult(status: 0, stdout: data)] {
            let runner = FakeProcessRunner(results: [response])
            await #expect(throws: ReleaseUpdateError.invalidResponse) {
                try await ReleaseUpdateChecker.check(currentVersion: "0.1.2", runner: runner)
            }
        }
        let denied = FakeProcessRunner(results: [ProcessResult(status: 0, stdout: data + "\n403")])
        await #expect(throws: ReleaseUpdateError.httpStatus(403)) {
            try await ReleaseUpdateChecker.check(currentVersion: "0.1.2", runner: denied)
        }
    }

    @Test func newerStableReleaseWithCompleteDMGOffersOfficialReleasePage() throws {
        let result = try ReleaseUpdateChecker.evaluate(data: release("v0.1.10"), status: 200, currentVersion: "0.1.2")
        #expect(result?.version == "0.1.10")
        #expect(result?.releaseURL.absoluteString == "https://github.com/muhshahabipour/ntfs-mac/releases/tag/v0.1.10")
    }

    @Test(arguments: ["v0.1.2", "v0.1.1", "v0.1"])
    func equalOrOlderReleaseNeverOffersDowngrade(tag: String) throws {
        #expect(try ReleaseUpdateChecker.evaluate(data: release(tag), status: 200, currentVersion: "0.1.2") == nil)
    }

    @Test func legacyTwoPartVersionIsComparedNumerically() throws {
        #expect(try ReleaseUpdateChecker.evaluate(data: release("v0.1.0"), status: 200, currentVersion: "0.1") == nil)
        #expect(try ReleaseUpdateChecker.evaluate(data: release("v0.1.1"), status: 200, currentVersion: "0.1")?.version == "0.1.1")
    }

    @Test func absentOrIncompleteDMGIsNotOffered() throws {
        #expect(throws: ReleaseUpdateError.unavailableAsset) { try ReleaseUpdateChecker.evaluate(data: release("v0.1.3", asset: "source.zip"), status: 200, currentVersion: "0.1.2") }
        #expect(throws: ReleaseUpdateError.unavailableAsset) { try ReleaseUpdateChecker.evaluate(data: release("v0.1.3", state: "open"), status: 200, currentVersion: "0.1.2") }
    }

    @Test func draftAndPrereleaseAreNotOffered() throws {
        #expect(throws: ReleaseUpdateError.unstableRelease) { try ReleaseUpdateChecker.evaluate(data: release("v0.1.3", draft: true), status: 200, currentVersion: "0.1.2") }
        #expect(throws: ReleaseUpdateError.unstableRelease) { try ReleaseUpdateChecker.evaluate(data: release("v0.1.3", prerelease: true), status: 200, currentVersion: "0.1.2") }
    }

    @Test(arguments: ["v0.1.3-beta", "v0.1.3/../../other", "v0..3", "v０.１.３", "v999999999999999999999999.1.0"])
    func malformedReleaseTagIsRejected(tag: String) throws {
        #expect(throws: ReleaseUpdateError.invalidVersion) { try ReleaseUpdateChecker.evaluate(data: release(tag), status: 200, currentVersion: "0.1.2") }
    }

    @Test func invalidCurrentVersionAndMalformedResponseAreNotUpToDate() throws {
        #expect(throws: ReleaseUpdateError.invalidVersion) { try ReleaseUpdateChecker.evaluate(data: release("v0.1.3"), status: 200, currentVersion: "?") }
        #expect(throws: ReleaseUpdateError.self) { try ReleaseUpdateChecker.evaluate(data: Data("not json".utf8), status: 200, currentVersion: "0.1.2") }
    }

    @Test(arguments: [403, 404, 429, 500])
    func HTTPFailureDoesNotBecomeUpToDate(status: Int) throws {
        #expect(throws: ReleaseUpdateError.httpStatus(status)) { try ReleaseUpdateChecker.evaluate(data: release("v0.1.3"), status: status, currentVersion: "0.1.2") }
    }
}
