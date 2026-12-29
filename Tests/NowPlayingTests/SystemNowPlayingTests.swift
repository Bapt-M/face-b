import FaceBCore
import Foundation
import Testing

@testable import NowPlaying

/// Stands in for `perl adapter.pl framework`: `stream` runs `streamBody`, other commands are logged.
struct FakeAdapter {
    let directory: URL

    init(streamBody: String) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("faceb-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = """
            cd "$(dirname "$0")"
            if [ "$1" = stream ]; then
            echo $$ >> pids
            \(streamBody)
            elif [ "$1" = get ]; then
            cat "client-${3#--bundle-id=}" 2>/dev/null || echo "[]"
            else
            echo "$*" >> commands
            fi
            """
        try script.write(to: directory.appendingPathComponent("adapter.sh"), atomically: true, encoding: .utf8)
    }

    var command: AdapterCommand {
        AdapterCommand(executable: "/bin/sh", arguments: [directory.appendingPathComponent("adapter.sh").path])
    }

    func emit(_ lines: String...) throws {
        try lines.joined().write(to: directory.appendingPathComponent("lines"), atomically: true, encoding: .utf8)
    }

    func log(_ name: String) -> [String] {
        let text = (try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    var pids: [pid_t] { log("pids").compactMap { pid_t($0) } }
}

private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor @Test func publishesStreamOutputAndStopKillsTheChild() async throws {
    let fake = try FakeAdapter(streamBody: "cat lines; exec sleep 30")
    try fake.emit(line(song("One")))
    let player = SystemNowPlaying(allowAllApps: false, command: fake.command)
    var changes = 0
    player.onChange = { changes += 1 }
    player.start()
    player.start()
    #expect(try await waitUntil { player.state.track?.title == "One" })
    #expect(changes == 1)
    #expect(fake.pids.count == 1)
    player.stop()
    #expect(try await waitUntil { !isAlive(fake.pids[0]) })
}

@MainActor @Test func restartsADeadChildWithGrowingDelaysUntilStopped() async throws {
    let fake = try FakeAdapter(streamBody: "cat lines; exit 1")
    try fake.emit(line(song("One")))
    let player = SystemNowPlaying(
        allowAllApps: false, command: fake.command, backoff: Backoff(initial: 0.05, maximum: 0.2))
    player.start()
    #expect(try await waitUntil { fake.pids.count >= 3 })
    #expect(player.state.track?.title == "One")
    // The restarted child says "playing" again just before it dies.
    #expect(try await waitUntil { !player.state.isPlaying })
    player.stop()
    try await Task.sleep(for: .milliseconds(300))
    let count = fake.pids.count
    try await Task.sleep(for: .milliseconds(500))
    #expect(fake.pids.count == count)
}

@Test func backoffDoublesUpToThirtySecondsAndResetsAfterAStableRun() {
    var backoff = Backoff()
    #expect((0..<7).map { _ in backoff.next(afterRunning: 0) } == [1, 2, 4, 8, 16, 30, 30])
    #expect(backoff.next(afterRunning: 60) == 1)
}

@MainActor @Test func commandsGoToTheAdapter() async throws {
    let fake = try FakeAdapter(streamBody: "cat lines; exec sleep 30")
    try fake.emit(line(song("One")))
    let player = SystemNowPlaying(allowAllApps: false, command: fake.command)
    player.start()
    defer { player.stop() }
    #expect(try await waitUntil { player.state.track != nil })
    let commands: [PlayerCommand] = [.play, .pause, .togglePlayPause, .next, .previous, .seek(12.5)]
    for (index, command) in commands.enumerated() {
        player.send(command)
        #expect(try await waitUntil { fake.log("commands").count == index + 1 })
    }
    #expect(fake.log("commands") == ["send 0", "send 1", "send 2", "send 4", "send 5", "seek 12500000"])
}

@MainActor @Test func commandsAreDroppedWhenAnotherAppOwnsTheMediaKeys() async throws {
    let fake = try FakeAdapter(streamBody: "cat lines; exec sleep 30")
    try fake.emit(line(song("One")), line(song("Video", source: "org.videolan.vlc")))
    let player = SystemNowPlaying(allowAllApps: false, command: fake.command)
    player.start()
    defer { player.stop() }
    #expect(try await waitUntil { player.state.track != nil && !player.state.isPlaying })
    player.send(.play)
    try await Task.sleep(for: .milliseconds(200))
    #expect(fake.log("commands").isEmpty)

    player.allowAllApps = true
    #expect(player.state.track?.title == "Video")
    player.send(.pause)
    #expect(try await waitUntil { fake.log("commands") == ["send 1"] })
}

@Test func bundledAdapterExitsWhenItsParentDies() async throws {
    let parent = Process()
    parent.executableURL = URL(fileURLWithPath: "/bin/sleep")
    parent.arguments = ["1"]
    try parent.run()

    let adapter = AdapterCommand.bundled
    let child = Process()
    child.executableURL = URL(fileURLWithPath: adapter.executable)
    child.arguments = adapter.arguments + ["stream", "--no-artwork"]
    child.environment = ["FACEB_PARENT_PID": "\(parent.processIdentifier)"]
    child.standardOutput = FileHandle.nullDevice
    try child.run()
    defer { if child.isRunning { child.terminate() } }

    try await Task.sleep(for: .milliseconds(500))
    #expect(child.isRunning, "the script and framework must load")
    for _ in 0..<300 where child.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!child.isRunning)
}

@MainActor @Test func aHelperThatDiesWithoutReportingIsFlaggedUnavailable() async throws {
    let fake = try FakeAdapter(streamBody: "if [ -f lines ]; then cat lines; exec sleep 30; fi; exit 1")
    let player = SystemNowPlaying(
        allowAllApps: false, command: fake.command, backoff: Backoff(initial: 0.05, maximum: 0.1))
    player.start()
    defer { player.stop() }
    #expect(try await waitUntil { player.isAdapterUnavailable })
    try fake.emit(line(song("One")))
    #expect(try await waitUntil { !player.isAdapterUnavailable && player.state.track != nil })
}

@MainActor @Test func readsDeezerItselfWhileABrowserHoldsTheSlot() async throws {
    let fake = try FakeAdapter(streamBody: "cat lines; while [ ! -f more ]; do sleep 0.05; done; cat more; exec sleep 30")
    try fake.emit(line(song("One")))
    let client = fake.directory.appendingPathComponent("client-\(deezer)")
    func deezerReports(_ title: String) throws {
        try JSONSerialization.data(withJSONObject: [song(title)]).write(to: client, options: .atomic)
    }
    let player = SystemNowPlaying(
        allowAllApps: true, command: fake.command, readInterval: 0.05, isRunning: { _ in true })
    player.start()
    defer { player.stop() }
    #expect(try await waitUntil { player.state.track != nil })

    try deezerReports("One")
    try line(song("Video", source: "com.apple.Safari"))
        .write(to: fake.directory.appendingPathComponent("more"), atomically: true, encoding: .utf8)
    #expect(try await waitUntil { !player.isControllable })
    player.send(.togglePlayPause)
    player.send(.next)
    try deezerReports("Two")
    #expect(try await waitUntil { player.state.track?.title == "Two" })
    #expect(player.state.isPlaying)
    #expect(player.history.map(\.title) == ["One"])
    #expect(!player.isControllable)
    #expect(fake.log("commands").isEmpty)

    try FileManager.default.removeItem(at: client)
    #expect(try await waitUntil { !player.state.isPlaying })
    #expect(player.state.track?.title == "Two")
}
