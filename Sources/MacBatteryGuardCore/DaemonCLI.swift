import Foundation

public enum CalibrationCLIAction: String, Sendable, Equatable {
    case start
    case pause
    case resume
    case cancel
}

public enum DaemonCLICommand: Sendable, Equatable {
    case serve
    case probe
    case selftest
    case testLowLimit
    case release
    case help
    case status(json: Bool)
    case limit(Int, json: Bool)
    case auto(json: Bool)
    case topUp(target: Int, json: Bool)
    case pause(json: Bool)
    case discharge(Int, json: Bool)
    case resume(json: Bool)
    case calibrate(CalibrationCLIAction, json: Bool)
    case powerMode(PowerModeLevel, json: Bool)

    public static let usageText = """
    usage: macbatteryguardd <command> [options]

    Daemon & Diagnostics:
      serve                             Run root helper Unix socket daemon
      probe                             Read-only hardware & SMC probe
      selftest                          Run built-in self-test suite
      test-low-limit                    Briefly test 75% limit on macOS 27+ (sudo)
      release                           Restore standard macOS limit on uninstall

    Local Control (via running helper, supports --json):
      status [--json]                   Show current battery & helper status
      limit <50-100> [--json]           Set manual charge limit
      auto [--json]                     Switch to Auto-Optimal mode
      topup [55-100] [--json]           One-time charge to target (default 100%)
      pause [--json]                    Hold charging at current percentage
      discharge <20-95> [--json]        Discharge to target while plugged in
      resume [--json]                   Resume normal charge-limit policy
      calibrate [start|pause|resume|cancel] [--json]
                                        Control 4-stage battery calibration
      powermode <auto|low|high> [--json]
                                        Switch macOS Power Mode
    """

    public static func parse(_ args: [String]) -> Result<DaemonCLICommand, DaemonCLIParseError> {
        if args.isEmpty { return .success(.serve) }

        var json = false
        var positional: [String] = []
        for arg in args {
            if arg == "--json" {
                json = true
            } else if arg == "-h" || arg == "--help" || arg == "help" {
                return .success(.help)
            } else if arg.hasPrefix("-") {
                return .failure(.invalidValue("Unknown flag '\(arg)'."))
            } else {
                positional.append(arg)
            }
        }

        guard let sub = positional.first?.lowercased() else {
            return .failure(.missingArgument("Missing subcommand."))
        }
        let rest = Array(positional.dropFirst())

        func ensureNoExtra() -> DaemonCLIParseError? {
            rest.isEmpty ? nil : .unexpectedArguments(rest)
        }

        switch sub {
        case "serve":
            if json || !rest.isEmpty { return .failure(.unexpectedArguments(rest)) }
            return .success(.serve)
        case "probe":
            if json || !rest.isEmpty { return .failure(.unexpectedArguments(rest)) }
            return .success(.probe)
        case "selftest":
            if json || !rest.isEmpty { return .failure(.unexpectedArguments(rest)) }
            return .success(.selftest)
        case "test-low-limit":
            if json || !rest.isEmpty { return .failure(.unexpectedArguments(rest)) }
            return .success(.testLowLimit)
        case "release":
            if json || !rest.isEmpty { return .failure(.unexpectedArguments(rest)) }
            return .success(.release)
        case "status":
            if let err = ensureNoExtra() { return .failure(err) }
            return .success(.status(json: json))
        case "auto":
            if let err = ensureNoExtra() { return .failure(err) }
            return .success(.auto(json: json))
        case "pause":
            if let err = ensureNoExtra() { return .failure(err) }
            return .success(.pause(json: json))
        case "resume":
            if let err = ensureNoExtra() { return .failure(err) }
            return .success(.resume(json: json))
        case "limit":
            guard rest.count == 1 else {
                return .failure(rest.isEmpty ? .missingArgument("limit requires a percentage (50-100).") : .unexpectedArguments(Array(rest.dropFirst())))
            }
            guard let pct = Int(rest[0]), AutomationAction.limitRange.contains(pct) else {
                return .failure(.invalidValue("limit must be an integer between 50 and 100."))
            }
            return .success(.limit(pct, json: json))
        case "topup":
            if rest.isEmpty {
                return .success(.topUp(target: 100, json: json))
            }
            guard rest.count == 1 else {
                return .failure(.unexpectedArguments(Array(rest.dropFirst())))
            }
            guard let pct = Int(rest[0]), AutomationAction.topUpTargetRange.contains(pct) else {
                return .failure(.invalidValue("topup target must be an integer between 55 and 100."))
            }
            return .success(.topUp(target: pct, json: json))
        case "discharge":
            guard rest.count == 1 else {
                return .failure(rest.isEmpty ? .missingArgument("discharge requires a target percentage (20-95).") : .unexpectedArguments(Array(rest.dropFirst())))
            }
            guard let pct = Int(rest[0]), AutomationAction.dischargeRange.contains(pct) else {
                return .failure(.invalidValue("discharge target must be an integer between 20 and 95."))
            }
            return .success(.discharge(pct, json: json))
        case "calibrate":
            if rest.isEmpty {
                return .success(.calibrate(.start, json: json))
            }
            guard rest.count == 1 else {
                return .failure(.unexpectedArguments(Array(rest.dropFirst())))
            }
            guard let action = CalibrationCLIAction(rawValue: rest[0].lowercased()) else {
                return .failure(.invalidValue("calibrate expects start, pause, resume, or cancel."))
            }
            return .success(.calibrate(action, json: json))
        case "powermode":
            guard rest.count == 1 else {
                return .failure(rest.isEmpty ? .missingArgument("powermode expects auto, low, or high.") : .unexpectedArguments(Array(rest.dropFirst())))
            }
            switch rest[0].lowercased() {
            case "auto": return .success(.powerMode(.automatic, json: json))
            case "low": return .success(.powerMode(.lowPower, json: json))
            case "high": return .success(.powerMode(.highPower, json: json))
            default:
                return .failure(.invalidValue("powermode expects auto, low, or high."))
            }
        default:
            return .failure(.unknownCommand(sub))
        }
    }
}

public enum DaemonCLIParseError: Error, LocalizedError, Sendable, Equatable {
    case unknownCommand(String)
    case missingArgument(String)
    case invalidValue(String)
    case unexpectedArguments([String])

    public var errorDescription: String? {
        switch self {
        case .unknownCommand(let cmd):
            return "Unknown command '\(cmd)'."
        case .missingArgument(let detail):
            return detail
        case .invalidValue(let detail):
            return detail
        case .unexpectedArguments(let extra):
            return "Unexpected argument(s): \(extra.joined(separator: " "))."
        }
    }
}
