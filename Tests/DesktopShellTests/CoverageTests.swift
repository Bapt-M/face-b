import CoreGraphics
import Testing
@testable import DesktopShell

private let area = CGRect(x: 0, y: 30, width: 1000, height: 700)

@Test func oneWindowOverTheWholeAreaCoversIt() {
    #expect(Coverage.isCovered(area, by: [CGRect(x: 0, y: 30, width: 1000, height: 700)]))
}

@Test func tiledWindowsCoverTogether() {
    #expect(Coverage.isCovered(area, by: [
        CGRect(x: 0, y: 30, width: 500, height: 700), CGRect(x: 500, y: 30, width: 500, height: 700),
    ]))
}

@Test func aGapLeavesTheDesktopVisible() {
    #expect(!Coverage.isCovered(area, by: [
        CGRect(x: 0, y: 30, width: 490, height: 700), CGRect(x: 500, y: 30, width: 500, height: 700),
    ]))
    #expect(!Coverage.isCovered(area, by: [CGRect(x: 100, y: 100, width: 800, height: 500)]))
    #expect(!Coverage.isCovered(area, by: []))
}
