@testable import CheckFixtures
import SwiftTLA
import Testing

struct DirectComposedStartTests {
    private struct LastChoice: RandomNumberGenerator {
        private(set) var draws = 0

        mutating func next() -> UInt64 {
            draws += 1
            return .max
        }
    }

    @Test("The complete owner supplies its member-dependent input domain")
    func memberDomain() throws {
        var owner = try FailingOwnerInputDomain(configuredWith: .init())
        #expect(try owner.isEnabled(.select(number: 1)))
        #expect(try !owner.isEnabled(.select(number: 2)))
        try owner.send(.select(number: 1))
        #expect(owner.counter.value == 1)
    }

    @Test("The configured value runs the owned handler once per accepted input")
    func configuredOwner() throws {
        typealias Home = LimitedDoorbell
        let settings = Home.Configuration(presses: 2)
        var home: Home = try Home(configuredWith: settings)
        #expect(home.presses == 2 && home.button.limit == 2)
        #expect(home.button.presses == 0 && home.lamp.lit == 0)
        try home.send(.press)
        #expect(home.button.presses == 1 && home.lamp.lit == 1)
        var rng = LastChoice()
        try home.send(.press, using: &rng)
        #expect(home.button.presses == 2 && home.lamp.lit == 2)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "presses < limit does not hold")) {
            try home.send(.press)
        }
        #expect(home.button.presses == 2 && home.lamp.lit == 2)
    }

    @Test("A seeded start picks one complete member product and sends keep the selected values")
    func chosenMembers() throws {
        typealias Home = InitialProductSystem
        var rng = LastChoice()
        var home: Home = try Home(using: &rng)
        #expect(rng.draws == 1)
        #expect(home.left.value == 2 && home.right.value == 5)
        try home.send(.announce)
        try home.send(.announce, using: &rng)
        #expect(rng.draws == 2)
        #expect(home.left.value == 2 && home.right.value == 5)
    }

    @Test("A public nested owner resumes its process and forwards outputs in order")
    func nestedProcess() throws {
        var rng = LastChoice()
        var owner: Outer = try Outer(using: &rng)
        for _ in 1...2 {
            #expect(try owner.send(.start) == [.first, .second])
            #expect(owner.middle.leaf.phase == 2)
            #expect(owner.middle.code == 12 && owner.code == 12)
            #expect(try owner.send(.reset, using: &rng).isEmpty)
            #expect(owner.middle.leaf.phase == 0)
            #expect(owner.middle.code == 0 && owner.code == 0)
        }
    }

    @Test("A linked value keeps its receiver and blocked inbox across sends and refusals")
    func linkedQueue() throws {
        var rng = LastChoice()
        var bell: LiveDoorbell = try LiveDoorbell(using: &rng)
        #expect(try bell.send(.press) == [.clicked, .rang(count: 1)])
        var muted = bell
        try muted.send(.mute)
        #expect(try muted.send(.press, using: &rng) == [.clicked])
        #expect(muted.button.presses == 2)

        // The rejected ring still occupies one of two slots. A press needs room for its one ring, so one more fits.
        #expect(try muted.send(.press, using: &rng) == [.clicked])
        #expect(muted.button.presses == 3)
        for _ in 1...2 {
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "A wire this step can send on is full")) {
                try muted.send(.press)
            }
            #expect(muted.button.presses == 3)
        }
        #expect(try bell.send(.press, using: &rng) == [.clicked, .rang(count: 2)])
        #expect(bell.button.presses == 2)
    }

    @Test("An owned value extracted from its holder keeps the same blocked queue")
    func extractedReceiver() throws {
        var hall = try DoorbellHall(configuredWith: .init())
        try hall.send(.mute)
        try hall.send(.press)
        try checkWaitingRing(hall.bell)
        #expect(hall.bell.button.presses == 1)
        try hall.send(.press)
        #expect(try !hall.isEnabled(.press))
        #expect(hall.bell.button.presses == 2)
    }

    /// One refused ring waits in the two-slot inbox: one more press fits, and the press after it waits for room.
    private func checkWaitingRing(_ state: LiveDoorbell) throws {
        var copy = state
        #expect(copy.button.presses == 1)
        #expect(try copy.isEnabled(.press))
        #expect(try copy.send(.press) == [.clicked])
        #expect(try !copy.isEnabled(.press))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "A wire this step can send on is full")) {
            try copy.send(.press)
        }
        #expect(copy.button.presses == 2)
    }

    @Test("An actor's model value retains the muted chime's pending ring")
    func actorValueKeepsQueue() async throws {
        let bell = try await LiveDoorbell.Actor()
        try await bell.send(.mute)
        try await bell.settle()
        let before = try await bell.isEnabled(.press)
        #expect(before)
        try await bell.send(.press)
        try await bell.settle()
        let state = try await bell.model
        try checkWaitingRing(state)
    }

    @MainActor
    @Test("A session's output value retains the ring queued by that exact input")
    func sessionValueKeepsQueue() throws {
        let bell = try LiveDoorbell(configuredWith: .init())
        var seen: [(LiveDoorbell.Output, LiveDoorbell)] = []
        let session = try bell.connect { event, state in seen.append((event, state)) }
        try session.send(.mute)
        try session.send(.press)
        session.close()
        #expect(seen.map { $0.0 } == [.clicked])
        let state = try #require(seen.first).1
        try checkWaitingRing(state)
        #expect(try bell.isEnabled(.press))
        #expect(bell.button.presses == 0)
    }

    @Test("Each newly opened checkout resumes with its own reply from one shared inventory")
    func addressedReplies() throws {
        let first = MemberID<LinkedProcedureCheckout>()
        let second = MemberID<LinkedProcedureCheckout>()
        var rng = LastChoice()
        var store: ProcedureCheckoutCopies = try ProcedureCheckoutCopies(using: &rng)
        try store.send(.open(id: second))
        #expect(store.checkouts[second]?.answered == true && store.checkouts[second]?.reserved == true)
        #expect(store.checkouts[first] == nil)
        try store.send(.open(id: first), using: &rng)
        #expect(store.checkouts[first]?.answered == true && store.checkouts[first]?.reserved == false)
        #expect(store.checkouts[second]?.answered == true && store.checkouts[second]?.reserved == true)
    }

    @Test("A configured linked owner keeps the completed writer as its roster grows")
    func configuredLinkedOwner() throws {
        typealias Home = ConfiguredLinkedCopies
        let settings = Home.Configuration(limit: 2)
        var rng = LastChoice()
        var home: Home = try Home(configuredWith: settings, using: &rng)
        #expect(home.limit == 2 && home.paired == 0)
        for count in 1...2 {
            try home.send(.pair(id: MemberID<CopiesLamp>()), using: &rng)
            #expect(home.paired == count)
            #expect(home.writer.finished && home.writer.first == 3 && home.writer.second == 6)
        }
    }
}
