import FaceBCore
import Foundation
import Testing

@Suite struct AmbienceTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    func date(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: hour, minute: minute))!
    }

    @Test(arguments: [
        (7, 59, Ambience.night),
        (8, 0, Ambience.day),
        (18, 59, Ambience.day),
        (19, 0, Ambience.night),
    ])
    func automaticFollowsTheClock(hour: Int, minute: Int, expected: Ambience) {
        #expect(AmbienceMode.auto.resolved(at: date(hour, minute), calendar: calendar) == expected)
    }

    @Test func forcedModesIgnoreTheClock() {
        #expect(AmbienceMode.day.resolved(at: date(23, 0), calendar: calendar) == .day)
        #expect(AmbienceMode.night.resolved(at: date(12, 0), calendar: calendar) == .night)
    }
}
