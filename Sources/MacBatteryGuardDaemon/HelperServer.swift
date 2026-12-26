import Darwin
import Foundation
import MacBatteryGuardCore

/// Only the administrator and the user sitting at the Mac may control the helper.
private func isAllowed(_ client: Int32) -> Bool {
    var user: uid_t = 0
    var group: gid_t = 0
    guard getpeereid(client, &user, &group) == 0 else { return false }
    if user == 0 || user == geteuid() { return true }
    var console = stat()
    return stat("/dev/console", &console) == 0 && console.st_uid == user
}

private let longestRequest = 256 * 1024

private func serve(_ client: Int32, _ controller: DaemonController) {
    defer { Darwin.close(client) }
    guard isAllowed(client) else { return }
    // A client that stops halfway must not keep a thread busy forever.
    var timeout = timeval(tv_sec: 3, tv_usec: 0)
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

    var request = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while request.count < longestRequest, request.last != 0x0A {
        let count = Darwin.read(client, &buffer, buffer.count)
        guard count > 0 else { break }
        request.append(contentsOf: buffer.prefix(count))
    }

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let response = (try? decoder.decode(HelperCommand.self, from: request)).map(controller.handle)
        ?? HelperResponse(ok: false, message: "Invalid command JSON")
    guard let output = try? encoder.encode(response) else { return }
    output.withUnsafeBytes { raw in
        var sent = 0
        while let base = raw.baseAddress, sent < output.count {
            let count = Darwin.write(client, base + sent, output.count - sent)
            if count <= 0 { return }
            sent += count
        }
    }
}

/// Answers the app on a Unix socket and runs the charge policy every five seconds.
func runHelperServer() -> Never {
    // Writing to an app that just quit must fail, not end the helper.
    signal(SIGPIPE, SIG_IGN)
    let controller = DaemonController()
    let path = HelperConstants.socketPath

    unlink(path)
    let server = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard server >= 0 else {
        fputs("Failed to create server socket (errno \(errno))\n", stderr)
        exit(1)
    }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    let bound = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    // Everyone may knock. `isAllowed` decides who is answered.
    guard bound == 0, chmod(path, 0o666) == 0, Darwin.listen(server, 16) == 0 else {
        fputs("Failed to listen on \(path) (errno \(errno))\n", stderr)
        exit(1)
    }

    let queue = DispatchQueue(label: "policy", qos: .utility)
    let sources = [SIGTERM, SIGINT].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
        source.setEventHandler {
            controller.stop()
            unlink(path)
            exit(0)
        }
        source.resume()
        return source
    }
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now(), repeating: .seconds(5))
    timer.setEventHandler { controller.tick() }
    timer.resume()
    controller.watchSleep(on: queue)
    controller.startEventMonitoring(on: queue)
    fputs("macbatteryguardd v\(daemonVersion) listening on \(path) (uid=\(geteuid()))\n", stderr)

    withExtendedLifetime((sources, timer)) { () -> Never in
        while true {
            let client = Darwin.accept(server, nil, nil)
            if client < 0 {
                usleep(100_000)
                continue
            }
            DispatchQueue.global(qos: .userInitiated).async { serve(client, controller) }
        }
    }
}
