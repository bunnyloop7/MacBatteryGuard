import Foundation

public struct AppVersion: Comparable, Sendable, Equatable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease?.isEmpty == true ? nil : prerelease
    }

    public var description: String {
        if let pre = prerelease {
            return "\(major).\(minor).\(patch)-\(pre)"
        }
        return "\(major).\(minor).\(patch)"
    }

    public static func parse(_ raw: String) -> AppVersion? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }
        // Strip build metadata (+...)
        if let plusIdx = trimmed.firstIndex(of: "+") {
            trimmed = String(trimmed[..<plusIdx])
        }
        let mainAndPre = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let coreParts = mainAndPre[0].split(separator: ".", omittingEmptySubsequences: false)
        guard coreParts.count >= 2 && coreParts.count <= 3 else { return nil }
        guard let major = Int(coreParts[0]), major >= 0,
              let minor = Int(coreParts[1]), minor >= 0 else { return nil }
        let patch: Int
        if coreParts.count == 3 {
            guard let p = Int(coreParts[2]), p >= 0 else { return nil }
            patch = p
        } else {
            patch = 0
        }
        let pre = mainAndPre.count == 2 ? String(mainAndPre[1]) : nil
        return AppVersion(major: major, minor: minor, patch: patch, prerelease: pre)
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (nil, .some): return false
        case (.some, nil): return true
        case (.some(let a), .some(let b)):
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    public enum UpdateComparison: Sendable, Equatable {
        case upToDate
        case updateAvailable(latest: AppVersion)
        case aheadOfLatest
    }

    public static func compare(current: String, latest: String) -> UpdateComparison? {
        guard let cur = parse(current), let lat = parse(latest) else { return nil }
        if cur < lat { return .updateAvailable(latest: lat) }
        if cur > lat { return .aheadOfLatest }
        return .upToDate
    }
}

public struct GitHubReleaseSummary: Codable, Sendable, Equatable {
    public let tagName: String
    public let htmlURL: String
    public let name: String?
    public let publishedAt: String?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case name
        case publishedAt = "published_at"
    }

    public init(tagName: String, htmlURL: String, name: String? = nil, publishedAt: String? = nil) {
        self.tagName = tagName
        self.htmlURL = htmlURL
        self.name = name
        self.publishedAt = publishedAt
    }
}
