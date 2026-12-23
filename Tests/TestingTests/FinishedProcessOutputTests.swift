import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

@Outputs enum LastSaleOut: Hashable, Sendable { case sold(ticket: Int) }

/// A counter that serves one customer and finishes. Its last step makes an output.
@TLAModel(outputs: LastSaleOut.self)
struct LastSaleCounter {
    private(set) var nextTicket = 0
    private(set) var nowServing = 0

    @Action mutating func pay() throws {
        try #when(nextTicket < 1, "The one ticket is already sold")
        nextTicket += 1
    }

    @Process private mutating func counter() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(nextTicket > nowServing)
        outputs.sold(ticket: nowServing)
        nowServing += 1
        return nowServing < 1
    }
}

@Suite("A finished process adds no state")
struct FinishedProcessOutputTests {
    /// Before the payment, after it, and after the sale. TLC's `Terminating` leaves every variable as it is.
    @Test("A last step that makes an output leads to one finished state")
    func oneFinishedState() async throws {
        let report = try await #check(LastSaleCounter.self)
        #expect(report.distinctStates == 3)
        #expect(report.depth == 3)
    }

    @Test("The output of the last step is delivered once")
    func outputOnce() throws {
        var machine = try LastSaleCounter.Machine.makeMachine()
        #expect(try machine.send(.pay) == [.sold(ticket: 0)])
        #expect(machine.state.nowServing == 1)
    }

    @Test("A refused input carries the reason its #when gives")
    func refusalText() throws {
        var machine = try LastSaleCounter.Machine.makeMachine()
        try machine.send(.pay)
        do {
            try machine.send(.pay)
            Issue.record("a second payment was accepted")
        } catch let error as GeneratedMachineError {
            #expect(error == .noMatchingSuccessor(reason: "The one ticket is already sold"))
            #expect("\(error)" == "noMatchingSuccessor: The one ticket is already sold")
        }
    }
}
