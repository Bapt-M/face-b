import AppKit
import FaceBCore
import Foundation

/// Now playing information and controls for the whole system, through mediaremote-adapter.
@MainActor
public final class SystemNowPlaying: NowPlayingProviding {
    public var state: PlaybackState { model.state }
    public var history: [Track] { model.history }
    public var onChange: (() -> Void)?

    /// True while the helper keeps dying before it reports anything.
    public private(set) var isAdapterUnavailable = false

    public var allowAllApps: Bool {
        get { model.allowAllApps }
        set {
            model.allowAllApps = newValue
            update { $0.refresh(now: Date()) }
            followOwnState()
        }
    }

    public var players: Set<MusicPlayer> {
        get { model.players }
        set {
            guard newValue != model.players else { return }
            model.players = newValue
            update { $0.refresh(now: Date()) }
            followOwnState()
        }
    }

    /// False while another application holds the now playing slot: commands would reach that one.
    public var isControllable: Bool { model.isControllable }

    private let command: AdapterCommand
    private var backoff: Backoff
    private var model: NowPlayingModel
    private var child: Process?
    private var isStarted = false
    private var hasReported = false
    private let isRunning: (String) -> Bool
    private let readInterval: TimeInterval
    /// Set while the followed players are read directly; outdates pending reads.
    private var ownRead: Int?
    private var ownReads = 0
    /// Outdates callbacks from children and restarts that are no longer wanted.
    private var generation = 0

    public convenience init(allowAllApps: Bool) {
        self.init(allowAllApps: allowAllApps, command: .bundled)
    }

    init(
        allowAllApps: Bool, command: AdapterCommand, backoff: Backoff = Backoff(), readInterval: TimeInterval = 3,
        isRunning: @escaping (String) -> Bool = {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        }
    ) {
        self.readInterval = readInterval
        self.isRunning = isRunning
        self.command = command
        self.backoff = backoff
        model = NowPlayingModel()
        model.allowAllApps = allowAllApps
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        launch()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        generation += 1
        ownRead = nil
        if let child { Self.end(child) }
        child = nil
        update { $0.lose(now: Date()) }
    }

    public func send(_ command: PlayerCommand) {
        // Commands reach whichever app owns the media keys, which must be the one on screen.
        guard model.isControllable else { return }
        let parameters: [String]
        switch command {
        case .play: parameters = ["send", "0"]
        case .pause: parameters = ["send", "1"]
        case .togglePlayPause: parameters = ["send", "2"]
        case .next: parameters = ["send", "4"]
        case .previous: parameters = ["send", "5"]
        case .seek(let position):
            guard position.isFinite else { return }
            parameters = ["seek", "\(Int(max(0, position) * 1_000_000))"]
        }
        let process = self.command.process(parameters)
        process.standardOutput = FileHandle.nullDevice
        try? process.run()
    }

    private func launch() {
        generation += 1
        let generation = generation
        hasReported = false
        let launched = Date()
        let process = command.process(["stream", "--micros"])
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
        } catch {
            childEnded(generation, launched: launched)
            return
        }
        child = process

        let output = pipe.fileHandleForReading
        let reader = Thread { [weak self] in
            var decoder = StreamDecoder()
            while case let data = output.availableData, !data.isEmpty {
                for snapshot in decoder.feed(data) {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.received(snapshot, generation) }
                    }
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.childEnded(generation, launched: launched) }
            }
        }
        reader.name = "NowPlaying reader"
        reader.start()
    }

    private func received(_ snapshot: Snapshot?, _ generation: Int) {
        guard generation == self.generation else { return }
        hasReported = true
        setAdapterUnavailable(false)
        update { $0.apply(snapshot, now: Date()) }
        followOwnState()
    }

    /// Reads the followed players themselves for as long as none of them holds the now playing slot.
    private func followOwnState() {
        guard isStarted, hasReported, !model.isControllable else {
            ownRead = nil
            return
        }
        guard ownRead == nil else { return }
        ownReads += 1
        ownRead = ownReads
        readOwnState(ownReads)
    }

    private func readOwnState(_ read: Int) {
        // The one on the turntable comes first.
        let current = model.state.track?.sourceBundleID
        let ids = MusicPlayer.allCases.filter(model.players.contains).map(\.bundleID)
            .sorted { first, _ in first == current }
            .filter(isRunning)
        let command = command
        DispatchQueue.global(qos: .utility).async {
            var found: [Snapshot] = []
            for id in ids where found.first?.isPlaying != true {
                let process = command.process(["get", "--micros", "--bundle-id=\(id)"])
                let pipe = Pipe()
                process.standardOutput = pipe
                guard (try? process.run()) != nil else { continue }
                let clients = StreamDecoder.clients(pipe.fileHandleForReading.readDataToEndOfFile())
                process.waitUntilExit()
                found += clients
                found.sort { $0.isPlaying && !$1.isPlaying }
            }
            let snapshot = found.first
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.readDone(snapshot, read) }
            }
        }
    }

    private func readDone(_ snapshot: Snapshot?, _ read: Int) {
        guard read == ownRead else { return }
        update { $0.applyOwn(snapshot, now: Date()) }
        DispatchQueue.main.asyncAfter(deadline: .now() + readInterval) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, read == self.ownRead else { return }
                self.readOwnState(read)
            }
        }
    }

    private func childEnded(_ generation: Int, launched: Date) {
        guard generation == self.generation else { return }
        if let child { Self.end(child) }
        child = nil
        ownRead = nil
        update { $0.lose(now: Date()) }
        if !hasReported { setAdapterUnavailable(true) }

        let delay = backoff.next(afterRunning: Date().timeIntervalSince(launched))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isStarted, generation == self.generation else { return }
                self.launch()
            }
        }
    }

    private func setAdapterUnavailable(_ value: Bool) {
        guard value != isAdapterUnavailable else { return }
        isAdapterUnavailable = value
        onChange?()
    }

    private func update(_ change: (inout NowPlayingModel) -> Void) {
        let before = (model.state, model.history, model.isControllable)
        change(&model)
        if before != (model.state, model.history, model.isControllable) { onChange?() }
    }

    private static func end(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(0.5)
        while process.isRunning, Date() < deadline { usleep(5_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}
