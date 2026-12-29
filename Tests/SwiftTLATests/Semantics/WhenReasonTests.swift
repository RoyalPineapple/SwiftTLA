@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros
import Testing

/// The reason a `#when` gives reaches the application in the error `send` and `step` throw.
struct WhenReasonTests {
    @Test("A refused send carries the reason of the #when that said no")
    func refusedSendCarriesTheReason() throws {
        var deli = try ReasonDeli.Machine.makeMachine()
        let before = deli.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Sandwich isn’t ready")) {
            try deli.send(.collect(number: 1))
        }
        #expect(deli.snapshot == before)
        do {
            try deli.send(.collect(number: 1))
            Issue.record("collect was taken before the sandwich was ready")
        } catch {
            #expect("\(error)" == "noMatchingSuccessor: Sandwich isn’t ready")
        }
    }

    @Test("The first #when that says no gives the reason")
    func theFirstRefusalGivesTheReason() throws {
        var deli = try ReasonDeli.Machine.makeMachine()
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "That ticket has not been bought")) {
            try deli.send(.make(number: 2))
        }
        try deli.send(.order)
        try deli.send(.make(number: 1))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Sandwich is already made")) {
            try deli.send(.make(number: 1))
        }
        try deli.send(.collect(number: 1))
    }

    @Test("A #when without a reason gives its condition as written")
    func noReasonGivesTheCondition() throws {
        var deli = try ReasonDeli.Machine.makeMachine()
        for _ in 0..<2 { try deli.send(.order) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "lastTicket < 2 does not hold")) {
            try deli.send(.order)
        }
    }

    @Test("An argument outside its @In values says so")
    func argumentOutsideItsValues() throws {
        var deli = try ReasonDeli.Machine.makeMachine()
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "number is not one of its @In values")) {
            try deli.send(.make(number: 3))
        }
    }

    @Test("Runs of a #oneOf refused for different reasons give every reason, in a fixed order")
    func everyRefusedRunGivesItsReason() throws {
        // The application takes the values of a `#oneOf` in a random order, so the first refused run varies.
        for _ in 0..<20 {
            var oven = try ReasonOven.Machine.makeMachine()
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(
                reason: "A large loaf needs a warm oven; A small loaf needs a warm oven")) { try oven.send(.bake) }
        }
    }

    @Test("Step carries the reason too")
    func stepCarriesTheReason() throws {
        var deli = try ReasonDeli.Machine.makeMachine()
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Sandwich isn’t ready")) {
            try deli.step(.collect(number: 1))
        }
    }
}

/// An oven whose two loaves are refused for different reasons while it is cold.
@TLAModel
struct ReasonOven {
    fileprivate(set) var warm = false
    fileprivate(set) var loaf = 0

    @Action mutating func heat() throws {
        try #when(!warm)
        warm = true
    }

    @Action mutating func bake() throws {
        let size = try #oneOf(1...2)
        try #when(size == 2 || warm, "A small loaf needs a warm oven")
        try #when(size == 1 || warm, "A large loaf needs a warm oven")
        loaf = size
    }
}
