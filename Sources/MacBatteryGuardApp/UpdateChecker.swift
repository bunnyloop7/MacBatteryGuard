import Foundation
import MacBatteryGuardCore

enum UpdateCheckState: Equatable {
    case idle
    case checking
    case upToDate(current: String)
    case updateAvailable(latest: String, url: URL)
    case failed(String)
}

/// Strictly manual on-click update check against GitHub Releases API.
/// Never runs automatically in the background, preserving the offline-by-default privacy guarantee.
enum ManualUpdateChecker {
    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/bunnyloop7/MacBatteryGuard/releases/latest")!
    private static let releasesFallbackURL = URL(string: "https://github.com/bunnyloop7/MacBatteryGuard/releases/latest")!

    static func check(currentVersion: String) async -> UpdateCheckState {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: latestReleaseAPI)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacBatteryGuard/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed("Invalid server response.")
            }
            guard http.statusCode == 200 else {
                return .failed("HTTP \(http.statusCode)")
            }
            let summary = try JSONDecoder().decode(GitHubReleaseSummary.self, from: data)
            guard let comparison = AppVersion.compare(current: currentVersion, latest: summary.tagName) else {
                return .failed("Unrecognized release tag: \(summary.tagName)")
            }
            switch comparison {
            case .updateAvailable(let latest):
                let url = URL(string: summary.htmlURL) ?? releasesFallbackURL
                return .updateAvailable(latest: latest.description, url: url)
            case .upToDate, .aheadOfLatest:
                return .upToDate(current: currentVersion)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
