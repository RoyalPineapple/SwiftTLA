@testable import SharedTypeFixtures
@testable import SwiftTLA
import Testing

/// A message that carries a type of the author prints it by its Swift names, not by its checked record.
/// `Tests/TestingTests/MessageTextTests.swift` reads whole reports.
@Suite("A message prints the author's own types")
struct MessageTextTests {
    enum Action: Sendable { case take(ticket: SharedTicket) }

    private let ticket = SharedTicket(owner: .busy, count: 2)

    @Test("an output shows a struct and its enum case")
    func output() {
        let output = TransitionEffectObservation(ticket, named: "sorted",
            fields: [.init("ticket", ticket), .init("owner", SharedPhase.idle)])
        #expect(output.swiftText() == "sorted(ticket: SharedTicket(owner: busy, count: 2), owner: idle)")
    }

    @Test("a request shows the action that was sent")
    func request() {
        let request = TransitionEffectObservation.door(Action.take(ticket: ticket), to: .member(0, "desk"),
            call: .init(name: "Take", arguments: [ticket.tlaValue]))
        #expect(request.swiftText() == "take(ticket: SharedTicket(owner: busy, count: 2))")
    }

    @Test("an answer names the call and the value it returned")
    func answer() throws {
        #expect(try _linkedResult(ticket, operation: "sort").swiftText()
            == "sort returned SharedTicket(owner: busy, count: 2)")
        #expect(try _linkedResult(ticket, operation: "Sort").swiftText(inputs: ["sort": "Sort"])
            == "sort returned SharedTicket(owner: busy, count: 2)")
    }
}
