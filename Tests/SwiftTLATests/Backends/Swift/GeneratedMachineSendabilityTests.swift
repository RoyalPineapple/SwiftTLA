import Testing
import SwiftTLA
import SwiftTLAMacros

// Public, non-frozen structs do not gain implicit Sendable conformance.
@TLAModel
public struct TransferableCounter {
    private(set) public var count: Int = 0

    @TLAName("transferableCounter") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count += 1
    }
}

@TLAModel
public struct ExplicitlyTransferableCounter: Sendable {
    private(set) public var count: Int = 0

    @TLAName("explicitlyTransferableCounter") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count += 1
    }
}

@Suite struct GeneratedMachineSendabilityTests {
    @Test("generated machine and scenario values have compiler-checked Sendable conformance")
    func generatedValueConformance() throws {
        func requireSendable<Value: Sendable>(_: Value.Type) {}
        requireSendable(TransferableCounter.self)
        requireSendable(TransferableCounter.State.self)
        requireSendable(TransferableCounter.Action.self)
        requireSendable(TransferableCounter.Identity.self)
        requireSendable(MachineOutcome<TransferableCounter>.self)
        requireSendable(MachineStep<TransferableCounter>.self)
        requireSendable(TransferableCounter.Property.self)
        requireSendable(TransferableCounter.Actor.self)
        requireSendable(ExplicitlyTransferableCounter.self)
        requireSendable(ScenarioExpectations.Configuration.self)
        requireSendable(CheckRequest<ScenarioExpectations>.self)
        var machine = try TransferableCounter.makeMachine()
        try machine.step(.advance)
        #expect(machine.state.count == 1)
    }
}
