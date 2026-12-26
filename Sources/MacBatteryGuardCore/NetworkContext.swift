import CryptoKit
import Darwin
import Foundation
import SystemConfiguration

public struct NetworkFingerprintInfo: Sendable, Equatable {
    /// Local salted SHA-256 fingerprint (`gw:<16hex>`), never containing raw router MACs or IPs.
    public let fingerprint: String
    /// Local BSD interface name (e.g., `en0`).
    public let interfaceName: String
    /// Short non-identifying suffix for UI preview (e.g., `en0 · #a1b2c3`).
    public let shortTag: String

    public init(fingerprint: String, interfaceName: String, shortTag: String) {
        self.fingerprint = fingerprint
        self.interfaceName = interfaceName
        self.shortTag = shortTag
    }
}

/// Resolves a privacy-preserving local fingerprint of the active default network gateway using
/// macOS `SystemConfiguration` (`SCDynamicStore`). Requires zero Location Services permissions,
/// zero network packets, and zero subprocesses.
public final class NetworkContextReader: Sendable {
    private let saltURL: URL

    public init(saltURL: URL? = nil) {
        if let saltURL {
            self.saltURL = saltURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first!
            self.saltURL = appSupport
                .appendingPathComponent("MacBatteryGuard", isDirectory: true)
                .appendingPathComponent("network-salt")
        }
    }

    public func currentFingerprint() -> NetworkFingerprintInfo? {
        guard let raw = Self.readPrimaryGatewayIdentity(),
              let salt = loadOrCreateSalt() else {
            return nil
        }
        let fp = Self.fingerprint(normalizedMAC: raw.identity, salt: salt)
        let suffix = String(fp.suffix(6))
        return NetworkFingerprintInfo(
            fingerprint: fp,
            interfaceName: raw.interfaceName,
            shortTag: "\(raw.interfaceName) · #\(suffix)"
        )
    }

    public static func normalizeMAC(_ raw: String) -> String? {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        for part in parts {
            guard part.count <= 2, let byte = UInt8(part, radix: 16) else { return nil }
            bytes.append(byte)
        }
        // Reject all-zero, broadcast, and multicast addresses.
        if bytes.allSatisfy({ $0 == 0 }) || bytes.allSatisfy({ $0 == 0xff }) || (bytes[0] & 0x01) != 0 {
            return nil
        }
        return bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
    }

    public static func fingerprint(normalizedMAC: String, salt: Data) -> String {
        var input = Data()
        input.append(salt)
        input.append(Data(":".utf8))
        input.append(Data(normalizedMAC.utf8))
        let digest = SHA256.hash(data: input)
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "gw:\(hex)"
    }

    private func loadOrCreateSalt() -> Data? {
        if let existing = try? Data(contentsOf: saltURL), existing.count >= 16 {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return nil
        }
        let data = Data(bytes)
        let dir = saltURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try data.write(to: saltURL, options: .atomic)
            chmod(saltURL.path, 0o600)
            return data
        } catch {
            return nil
        }
    }

    // MARK: - SystemConfiguration SCDynamicStore Reader

    private static func isIgnoredInterface(_ name: String) -> Bool {
        name.hasPrefix("utun")
            || name.hasPrefix("ipsec")
            || name.hasPrefix("ppp")
            || name.hasPrefix("lo")
            || name.hasPrefix("awdl")
            || name.hasPrefix("llw")
    }

    private static func readPrimaryGatewayIdentity() -> (interfaceName: String, identity: String)? {
        guard let store = SCDynamicStoreCreate(nil, "com.bunnyloop7.MacBatteryGuard.network" as CFString, nil, nil),
              let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let primaryService = global["PrimaryService"] as? String,
              let primaryInterface = global["PrimaryInterface"] as? String,
              !primaryInterface.isEmpty,
              !isIgnoredInterface(primaryInterface) else {
            return nil
        }

        let serviceKey = "State:/Network/Service/\(primaryService)/IPv4" as CFString
        guard let serviceDict = SCDynamicStoreCopyValue(store, serviceKey) as? [String: Any] else {
            return nil
        }

        let iface = (serviceDict["ConfirmedInterfaceName"] as? String)
            ?? (serviceDict["InterfaceName"] as? String)
            ?? primaryInterface
        guard !isIgnoredInterface(iface) else { return nil }

        if let rawMAC = serviceDict["ARPResolvedHardwareAddress"] as? String,
           let normalized = normalizeMAC(rawMAC) {
            return (interfaceName: iface, identity: normalized)
        }
        if let signature = serviceDict["NetworkSignature"] as? String,
           let extractedMAC = extractMACFromNetworkSignature(signature),
           let normalized = normalizeMAC(extractedMAC) {
            return (interfaceName: iface, identity: normalized)
        }
        return nil
    }

    public static func extractMACFromNetworkSignature(_ signature: String) -> String? {
        for part in signature.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if let range = trimmed.range(of: "RouterHardwareAddress=") {
                return String(trimmed[range.upperBound...])
            }
        }
        return nil
    }
}
