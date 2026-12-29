import Foundation

/// How to run the mediaremote-adapter script; its function name and parameters are appended.
struct AdapterCommand: Sendable {
    var executable: String
    var arguments: [String]

    /// macOS only lets entitled binaries such as the system perl use MediaRemote.
    static var bundled: AdapterCommand {
        let resources = NowPlayingResources.directory
        return AdapterCommand(
            executable: "/usr/bin/perl",
            arguments: [
                resources.appendingPathComponent("mediaremote-adapter/bin/mediaremote-adapter.pl").path,
                resources.appendingPathComponent("MediaRemoteAdapter.framework").path,
            ])
    }

    func process(_ parameters: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments + parameters
        var environment = ProcessInfo.processInfo.environment
        environment["FACEB_PARENT_PID"] = "\(getpid())"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }
}

struct Backoff: Sendable {
    var initial: TimeInterval = 1
    var maximum: TimeInterval = 30
    private var current: TimeInterval?

    init(initial: TimeInterval = 1, maximum: TimeInterval = 30) {
        self.initial = initial
        self.maximum = maximum
    }

    mutating func next(afterRunning uptime: TimeInterval) -> TimeInterval {
        if uptime >= maximum { current = nil }
        let delay = current.map { min($0 * 2, maximum) } ?? initial
        current = delay
        return delay
    }
}
