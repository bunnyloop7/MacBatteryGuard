import Foundation

public enum CalibrationCLIAction: String, Sendable, Equatable {
    case start
    case pause
    case resume
    case cancel
}

public enum AwakeCLICommand: Sendable, Equatable {
    case status
    case ensure(minutes: Int?, keepDisplayAwake: Bool?, allowClosedLidDisplay: Bool?)
    case start(minutes: Int?, keepDisplayAwake: Bool?, allowClosedLidDisplay: Bool?)
    case stop(sessionId: String?, force: Bool)
    case preflight
    case display(keepDisplayAwake: Bool, allowClosedLidDisplay: Bool?)
    case schema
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
    case awake(AwakeCLICommand, json: Bool)

    public static let usageText = """
    usage: macbatteryguardd <command> [options]

    Daemon & Diagnostics:
      serve                             Run root helper Unix socket daemon
      probe                             Read-only hardware & SMC probe
      selftest                          Run built-in self-test suite
      test-low-limit                    Briefly test 75% limit on macOS 27+ (sudo)
      release                           Restore standard macOS limit on uninstall

    Awake Control (via running menu bar app; no root helper required):
      awake status [--json]             Read-only awake, lid-hold, display & safety status
      awake ensure <dur|forever> [--display] [--closed-lid-display] [--json]
                                        Create or extend shared session (e.g. 30m, 2h, forever)
      awake start <dur|forever> [--display] [--closed-lid-display] [--json]
                                        Start a fresh session (refuses if one is already active)
      awake stop [--session <id>] [--force] [--json]
                                        Stop manual session (with --session, only if matching)
      awake preflight [--json]          Read-only check immediately before closing the lid
      awake display <on|off> [--closed-lid] [--json]
                                        Toggle display awake (optional experimental closed-lid dim)
      awake schema                      Print JSON command & exit-code contract

    Battery Control (via running root helper, supports --json):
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

    /// Parses durations like `15m`, `30m`, `2h`, `12h`, or `forever`/`inf` (`nil` = indefinite).
    public static func parseAwakeDuration(_ raw: String) -> Result<Int?, DaemonCLIParseError> {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "forever" || lower == "inf" || lower == "indefinite" || lower == "∞" {
            return .success(nil)
        }
        if lower.hasSuffix("m"), let mins = Int(lower.dropLast()), mins >= 1, mins <= AwakeSession.maxMinutes {
            return .success(mins)
        }
        if lower.hasSuffix("h"), let hrs = Int(lower.dropLast()), AwakeSession.hourRange.contains(hrs) {
            return .success(hrs * 60)
        }
        return .failure(.invalidValue("Duration must be <1-720>m, <1-12>h, or 'forever' (got '\(raw)')."))
    }

    private static func parseAwakeSubcommand(_ args: [String]) -> Result<DaemonCLICommand, DaemonCLIParseError> {
        var json = false
        var display = false
        var closedLidDisplay = false
        var force = false
        var sessionId: String?
        var positional: [String] = []

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--json":
                json = true
            case "--display":
                display = true
            case "--closed-lid-display", "--closed-lid":
                closedLidDisplay = true
            case "--force":
                force = true
            case "--session":
                guard i + 1 < args.count else {
                    return .failure(.missingArgument("--session requires a session ID."))
                }
                sessionId = args[i + 1]
                i += 1
            case "-h", "--help", "help":
                return .success(.help)
            default:
                if arg.hasPrefix("-") {
                    return .failure(.invalidValue("Unknown flag '\(arg)'."))
                }
                positional.append(arg)
            }
            i += 1
        }

        guard let action = positional.first?.lowercased() else {
            return .failure(.missingArgument("awake requires a subcommand (status, ensure, start, stop, preflight, display, schema)."))
        }
        let rest = Array(positional.dropFirst())

        switch action {
        case "status":
            if display || closedLidDisplay || force || sessionId != nil {
                return .failure(.invalidValue("awake status does not accept session modification flags."))
            }
            if !rest.isEmpty { return .failure(.unexpectedArguments(rest)) }
            return .success(.awake(.status, json: json))
        case "preflight":
            if display || closedLidDisplay || force || sessionId != nil {
                return .failure(.invalidValue("awake preflight does not accept session modification flags."))
            }
            if !rest.isEmpty { return .failure(.unexpectedArguments(rest)) }
            return .success(.awake(.preflight, json: json))
        case "schema":
            if !rest.isEmpty { return .failure(.unexpectedArguments(rest)) }
            return .success(.awake(.schema, json: true))
        case "ensure", "start":
            if force || sessionId != nil {
                return .failure(.invalidValue("awake \(action) does not accept --force or --session."))
            }
            guard rest.count == 1 else {
                return .failure(rest.isEmpty
                    ? .missingArgument("awake \(action) requires a duration (e.g. 30m, 2h, forever).")
                    : .unexpectedArguments(Array(rest.dropFirst())))
            }
            switch parseAwakeDuration(rest[0]) {
            case .failure(let err):
                return .failure(err)
            case .success(let mins):
                let keepDisp: Bool? = (display || closedLidDisplay) ? true : nil
                let closedDisp: Bool? = closedLidDisplay ? true : nil
                let cmd: AwakeCLICommand = action == "ensure"
                    ? .ensure(minutes: mins, keepDisplayAwake: keepDisp, allowClosedLidDisplay: closedDisp)
                    : .start(minutes: mins, keepDisplayAwake: keepDisp, allowClosedLidDisplay: closedDisp)
                return .success(.awake(cmd, json: json))
            }
        case "stop":
            if display || closedLidDisplay {
                return .failure(.invalidValue("awake stop does not accept display flags."))
            }
            if !rest.isEmpty { return .failure(.unexpectedArguments(rest)) }
            return .success(.awake(.stop(sessionId: sessionId, force: force), json: json))
        case "display":
            if force || sessionId != nil || display {
                return .failure(.invalidValue("awake display only accepts on|off and optional --closed-lid."))
            }
            guard rest.count == 1 else {
                return .failure(rest.isEmpty
                    ? .missingArgument("awake display expects 'on' or 'off'.")
                    : .unexpectedArguments(Array(rest.dropFirst())))
            }
            switch rest[0].lowercased() {
            case "on":
                return .success(.awake(.display(keepDisplayAwake: true, allowClosedLidDisplay: closedLidDisplay ? true : nil), json: json))
            case "off":
                return .success(.awake(.display(keepDisplayAwake: false, allowClosedLidDisplay: false), json: json))
            default:
                return .failure(.invalidValue("awake display expects 'on' or 'off'."))
            }
        default:
            return .failure(.unknownCommand("awake \(action)"))
        }
    }

    public static func parse(_ args: [String]) -> Result<DaemonCLICommand, DaemonCLIParseError> {
        if args.isEmpty { return .success(.serve) }
        if args[0].lowercased() == "awake" {
            return parseAwakeSubcommand(Array(args.dropFirst()))
        }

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
