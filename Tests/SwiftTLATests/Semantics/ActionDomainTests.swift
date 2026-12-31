import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct ActionDomainTests {
    @Test("An independent observation cannot contribute to a refused step's explanation")
    func independentProbe() throws {
        let guest = try SelectedRecordAction(configuredWith: .init())
        let outside = guest.query
        let refusals = RefusalReasons()
        try forEachSuccessor(of: 0, resuming: .init(picking: nil, refusals: refusals), { _, _ in
            #expect(try !guest.isEnabled(.write(packet: outside)))
            throw Refusal(reason: "Outer refusal")
        }, { _, _ in Issue.record("A refused step produced a successor") })
        #expect(refusals.reason == "Outer refusal")
    }

    @Test("Selected record enabledness agrees with dispatch by formal record identity")
    func selectsByFormalRecordIdentity() throws {
        var machine = try SelectedRecordAction(configuredWith: .init())
        let allowed = SelectedRecordAction.Packet(count: 1, ready: false)
        let outside = machine.query
        #expect(outside != allowed)
        #expect(try !machine.isEnabled(.write(packet: outside)))
        #expect(try !machine.isEnabled(.probe))
        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "isEnabled(.action(.write(packet: query))) does not hold; packet is not one of its @In values")) { try machine.send(.probe) }
        #expect(machine.snapshot == before)
        try machine.send(.write(packet: allowed))
        try machine.send(.probe)
        #expect(machine.seen)
    }

    @Test("Deep set operations preserve argument membership, grouping and the following action")
    func dispatchesNestedSetDomain() throws {
        var machine = try NestedSetActionDomain(configuredWith: .init(limit: 3))
        #expect(try machine.actionCandidates() == [.select(item: 2), .select(item: 3), .reset])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "item is not one of its @In values")) { try machine.send(.select(item: 1)) }
        try machine.send(.select(item: 2))
        #expect(machine.value == 2)
        try machine.send(.reset)
        #expect(machine.value == 0)
    }
}
