@_spi(Checking) @testable import SwiftTLA
import Testing

struct LeafRoomTests {
    private typealias Owner = _CheckedSubject<LeafRoomListener>

    @Test func localTurnBehindFullOutbox() throws {
        let start = try Owner(configuredWith: .init())
        var full = start
        try full.step(._inside_sender(.first))
        var rejected: [Owner.Action] = []
        var admitted: [Owner.Action] = []
        try full.visitOutcomes(for: nil) { event in
            switch event {
            case .attempt: break
            case .capacityRejected(let action): rejected.append(action)
            case .step(let step): admitted.append(step.action)
            }
            return true
        }
        #expect(rejected == [._inside_sender(.publish)])
        #expect(admitted == [.deliver_sender_outputs])

        // Each getter must request its own evidence, including the antecedent
        // that is referenced only by the key path of the leads-to mark.
        for property in [Owner.Property.sender(.ready), .sender(.beforeStart)] {
            let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 5,
                checking: .init(properties: [property], checkDeadlock: false))
            #expect(graph.stateCount == 4 && graph.edgeCount == 4)
            #expect(graph.temporalResults[property]?.status == .satisfied)
        }
    }

    @Test func completedTurnStaysDisabled() throws {
        let start = try Owner(configuredWith: .init())
        let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 5,
            checking: .init(properties: [.sender(.restarts)], checkDeadlock: false))
        #expect(graph.temporalResults[.sender(.restarts)]?.status == .violated)
    }

    @Test func standaloneLeafUsesItsOwnRow() throws {
        let graph = try ReachabilityGraph(initialMachines: LeafRoomPublisher.initialMachines(), maximumStates: 5,
            checking: .init(properties: [.ready, .restarts], checkDeadlock: false))
        #expect(graph.temporalResults[.ready]?.status == .satisfied)
        #expect(graph.temporalResults[.restarts]?.status == .violated)
    }
}
