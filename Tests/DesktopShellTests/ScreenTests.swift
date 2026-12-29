import CoreGraphics
import Testing

@testable import DesktopShell

private let main = DisplayInfo(id: "A", name: "Principal", frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
private let left = DisplayInfo(id: "B", name: "Second", frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080))

@Test func viewRectConvertsOnMainScreen() {
    let global = ScreenCoordinates.globalRect(for: CGRect(x: 10, y: 20, width: 100, height: 50), in: main.frame)
    #expect(global == CGRect(x: 10, y: 912, width: 100, height: 50))
}

@Test func viewRectConvertsOnScreenWithNegativeOrigin() {
    let view = CGRect(x: 10, y: 20, width: 100, height: 50)
    let global = ScreenCoordinates.globalRect(for: view, in: left.frame)
    #expect(global == CGRect(x: -1910, y: 810, width: 100, height: 50))
    #expect(ScreenCoordinates.viewRect(for: global, in: left.frame) == view)
}

@Test func nilSelectsEveryScreen() {
    #expect(ScreenSelection.selected(from: [main, left], enabled: nil) == [main, left])
}

@Test func emptySelectsNoScreen() {
    #expect(ScreenSelection.selected(from: [main, left], enabled: []).isEmpty)
}

@Test func disconnectedScreensAreIgnored() {
    #expect(ScreenSelection.selected(from: [main, left], enabled: ["B", "gone"]) == [left])
    #expect(ScreenSelection.selected(from: [main], enabled: ["gone"]).isEmpty)
}

@Test func builtInScreenStandsInForMissingScreens() {
    var mac = main
    mac.isBuiltIn = true
    #expect(ScreenSelection.selected(from: [mac], enabled: ["B"]) == [mac])
    #expect(ScreenSelection.selected(from: [mac, left], enabled: ["B"]) == [left])
    #expect(ScreenSelection.selected(from: [mac, left], enabled: ["gone"]) == [mac])
    #expect(ScreenSelection.selected(from: [mac], enabled: []).isEmpty)
}

@Test func switchingScreensKeepsDisconnectedChoices() {
    let both = [main, left]
    #expect(ScreenSelection.setting("A", enabled: false, in: nil, connected: both) == ["B"])
    #expect(ScreenSelection.setting("A", enabled: true, in: ["B"], connected: both) == nil)
    #expect(ScreenSelection.setting("A", enabled: true, in: ["gone"], connected: [main]) == ["gone", "A"])
}

@Test func visibilityNeedsEveryCondition() {
    var conditions = VisibilityConditions()
    #expect(conditions.isVisible(occluded: false))
    #expect(!conditions.isVisible(occluded: true))
    conditions.displaysAsleep = true
    #expect(!conditions.isVisible(occluded: false))
    conditions = VisibilityConditions(sessionInactive: true)
    #expect(!conditions.isVisible(occluded: false))
}
