import Foundation
import MurmelCore
import Testing
@testable import Murmel

private let screen = CGRect(x: 0, y: 80, width: 1_440, height: 795)

@Test func theBarStandsInTheMiddleOfItsEdge() {
    let bottom = BarPlace.frame(.bottom, in: screen), left = BarPlace.frame(.left, in: screen), right = BarPlace.frame(.right, in: screen)
    #expect(bottom.midX == screen.midX && bottom.minY == 86)
    #expect(left.minX == 6 && left.midY == screen.midY)
    #expect(right.maxX == 1_434 && right.midY == screen.midY)
    for frame in [bottom, left, right] { #expect(screen.contains(frame)) }
    // A second screen to the left has negative coordinates.
    let second = CGRect(x: -1_920, y: 200, width: 1_920, height: 1_055)
    #expect(second.contains(BarPlace.frame(.right, in: second)))
}

@Test func theBarGoesToTheClosestEdge() {
    #expect(BarPlace.edge(at: CGPoint(x: 700, y: 100), in: screen) == .bottom)
    #expect(BarPlace.edge(at: CGPoint(x: 40, y: 500), in: screen) == .left)
    #expect(BarPlace.edge(at: CGPoint(x: 1_400, y: 500), in: screen) == .right)
}

@Test func theVisiblePartIsTurnedAround() {
    // A window counts from the top, a screen from the bottom.
    let window = CGRect(x: 100, y: 200, width: 480, height: 120)
    #expect(BarPlace.onScreen(CGRect(x: 10, y: 90, width: 50, height: 20), window: window) == CGRect(x: 110, y: 210, width: 50, height: 20))
}

@MainActor @Test func aMessageGoesAwayByItselfButNotUnderThePointer() async throws {
    let bar = BarModel()
    bar.isHovered = true
    bar.tell("Copied", for: .milliseconds(10))
    try await Task.sleep(for: .milliseconds(80))
    #expect(bar.content == .message("Copied"))
    bar.isHovered = false
    await until { bar.content == .resting }
}

@MainActor @Test func aButtonOfTheBarWorksOnce() throws {
    let bar = BarModel()
    var count = 0
    bar.tell("Cancelled", actions: [.init(title: "Undo") { count += 1 }])
    try #require(bar.actions.first).run()
    #expect(count == 1 && bar.content == .resting && bar.actions.isEmpty)
}

@MainActor @Test func aLateStartNeverCoversWhatCameAfterIt() async throws {
    let bar = BarModel()
    bar.show(.recording(isCommand: false), after: .milliseconds(20))
    #expect(bar.content == .resting)
    bar.rest()
    try await Task.sleep(for: .milliseconds(60))
    #expect(bar.content == .resting)
    bar.add(level: 1)
    bar.show(.recording(isCommand: false))
    #expect(bar.levels.allSatisfy { $0 == 0 } && bar.levels.count == 18)
}
