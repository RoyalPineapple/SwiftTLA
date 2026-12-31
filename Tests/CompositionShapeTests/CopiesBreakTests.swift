@testable import SwiftTLA
import Testing

/// The two linked-copy regressions under soundness/review-linked-copies.
@Suite("The checker agrees with TLC on linked copy lifetimes and admission")
struct CopiesBreakTests {
    /// A send to a full copy waits. TLC found 81 states and 198 transitions.
    @Test func aSendToAFullCopyWaits() throws {
        typealias M = _CheckedSubject<H_Poke>
        let graph = try ReachabilityGraph(initialMachines: M.initialMachines(copies: ["ms": 2]),
            maximumStates: 81, checking: ModelChecks(properties: Set(M.Property.allCases), checkDeadlock: true))
        #expect(graph.stateCount == 81)
        #expect(graph.edgeCount == 198)
        #expect(graph.safetyViolations.isEmpty)
    }

    /// The service drops the reply to a retired copy. TLC found 339 states and no refused message.
    @Test func anAnswerToARemovedCopyGoesToNoOne() throws {
        typealias M = _CheckedSubject<H_Ask>
        let graph = try ReachabilityGraph(initialMachines: M.initialMachines(copies: ["ms": 2]),
            maximumStates: 339, checking: ModelChecks(properties: Set(M.Property.allCases), checkDeadlock: false))
        #expect(graph.stateCount == 339)
        #expect(graph.safetyViolations.isEmpty)
    }
}
