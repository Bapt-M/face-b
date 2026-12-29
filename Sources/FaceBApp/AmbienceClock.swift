import AppKit

/// Calls back whenever the automatic ambience may have changed.
@MainActor
final class AmbienceClock: NSObject {
    private let onTick: () -> Void
    private var timer: Timer?

    init(onTick: @escaping () -> Void) {
        self.onTick = onTick
        super.init()
    }

    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(changed), name: NSWorkspace.didWakeNotification, object: nil)
        for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
        schedule()
    }

    static func nextBoundary(after date: Date, calendar: Calendar) -> Date? {
        [8, 19].compactMap {
            calendar.nextDate(after: date, matching: DateComponents(hour: $0, minute: 0), matchingPolicy: .nextTime)
        }.min()
    }

    private func schedule() {
        timer?.invalidate()
        guard let next = Self.nextBoundary(after: Date(), calendar: .current) else { return }
        let timer = Timer(
            fireAt: next.addingTimeInterval(1), interval: 0, target: self, selector: #selector(changed),
            userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // Time zone notifications may be posted from another thread.
    @objc nonisolated private func changed() {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                NSTimeZone.resetSystemTimeZone()
                self.schedule()
                self.onTick()
            }
        }
    }
}
