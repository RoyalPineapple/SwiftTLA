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
        requireSendable(TransferableCounter.Machine.self)
        requireSendable(TransferableCounter.State.self)
        requireSendable(TransferableCounter.Action.self)
        requireSendable(TransferableCounter.Machine.Snapshot.self)
        requireSendable(MachineOutcome<TransferableCounter.Machine>.self)
        requireSendable(MachineStep<TransferableCounter.Machine>.self)
        requireSendable(TransferableCounter.Machine.Property.self)
        requireSendable(TransferableCounter.Machine.Actor.self)
        requireSendable(ExplicitlyTransferableCounter.Machine.self)
        requireSendable(ScenarioExpectations.Configuration.self)
        requireSendable(CheckRequest<ScenarioExpectations.Machine>.self)
        var machine = try TransferableCounter.Machine.makeMachine()
        try machine.step(.advance)
        #expect(machine.state.count == 1)
    }
}
