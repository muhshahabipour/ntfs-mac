import Foundation

/// Information only: downloading and installing an update is always a user action.
public struct ReleaseUpdate: Equatable, Sendable {
    public let version: String
    public let releaseURL: URL
}

public enum ReleaseUpdateError: Error, Equatable, Sendable {
    case httpStatus(Int), invalidResponse, invalidVersion, unstableRelease, unavailableAsset
}

public enum ReleaseUpdateChecker {
    private static let endpoint = URL(string: "https://api.github.com/repos/muhshahabipour/ntfs-mac/releases/latest")!
    private static let releaseBase = "https://github.com/muhshahabipour/ntfs-mac/releases/tag/"

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let state: String }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    /// Query the official public GitHub endpoint with the built-in macOS HTTPS client.
    /// A fixed executable and argv, no shell/config file, credentials, redirects or disk commands.
    public static func check(currentVersion: String, runner: any ProcessRunning = SystemProcessRunner()) async throws -> ReleaseUpdate? {
        let response = try await runner.run("/usr/bin/curl", [
            "-q", "--proto", "=https", "--connect-timeout", "8", "--max-time", "15",
            "--max-filesize", "1000000", "--silent", "--show-error", "--header", "Accept: application/vnd.github+json",
            "--user-agent", "NTFS-UpdateChecker", "--write-out", "\n%{http_code}", endpoint.absoluteString
        ])
        guard response.status == 0, let separator = response.stdout.lastIndex(of: "\n"),
              let status = Int(response.stdout[response.stdout.index(after: separator)...]) else {
            throw ReleaseUpdateError.invalidResponse
        }
        let data = Data(response.stdout[..<separator].utf8)
        return try evaluate(data: data, status: status, currentVersion: currentVersion)
    }

    /// Separately testable, fail-closed evaluation of a GitHub release response.
    public static func evaluate(data: Data, status: Int, currentVersion: String) throws -> ReleaseUpdate? {
        guard status == 200 else { throw ReleaseUpdateError.httpStatus(status) }
        guard data.count <= 1_000_000, let release = try? JSONDecoder().decode(Release.self, from: data) else {
            throw ReleaseUpdateError.invalidResponse
        }
        guard !release.draft, !release.prerelease else { throw ReleaseUpdateError.unstableRelease }
        let tag = release.tag_name
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard let current = numericVersion(currentVersion), let latest = numericVersion(version) else {
            throw ReleaseUpdateError.invalidVersion
        }
        guard current.lexicographicallyPrecedes(latest) else { return nil }
        guard release.assets.contains(where: { $0.name == "NTFS-\(version).dmg" && $0.state == "uploaded" }) else {
            throw ReleaseUpdateError.unavailableAsset
        }
        // Construct the link from the validated numeric tag; never trust a URL in remote metadata.
        guard let url = URL(string: releaseBase + tag) else { throw ReleaseUpdateError.invalidResponse }
        return ReleaseUpdate(version: version, releaseURL: url)
    }

    private static func numericVersion(_ version: String) -> [Int]? {
        let components = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(components.count) else { return nil }
        var numbers: [Int] = []
        for component in components {
            guard !component.isEmpty, component.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = Int(component) else { return nil }
            numbers.append(value)
        }
        if numbers.count == 2 { numbers.append(0) }
        return numbers
    }
}
