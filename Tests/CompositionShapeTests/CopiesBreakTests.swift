@testable import SwiftTLA
import Testing

/// The composer over the generated conformance agrees with TLC on the break-test's holders of linked copies, with
/// every input given (the start's inputs alone leave out `poke` and `cycle`). TLC's counts are the break-test's
/// (project files soundness/review-linked-copies/REPORT.md); TLC finds no error in either.
@Suite("The composer agrees with TLC where the break-test of linked copies attacked")
struct CopiesBreakTests {
    static func explored<Spec: SystemSpecification>(_: Spec.Type, inputs: [Spec.Model._Action]) throws
        -> LinkedCompositionGraph
    where Spec.Model: _LinkedComposable, Spec.Model._Action == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        let start = try #require(try SystemMachine<Spec>.initialMachines(copies: ["ms": 2]).first)
        let composition = try #require(LinkedComposition(composing: try start._systemModel(),
                                                         inputs: inputs.map(Spec.Model._linkedInput)))
        return composition.explore()
    }

    /// A send to a full copy waits: TLC 81 states, 198 edges.
    @Test func aSendToAFullCopyWaits() throws {
        let ids = [MemberID<M_NNN>(number: 1), MemberID<M_NNN>(number: 2)]
        let graph = try Self.explored(H_Poke._SwiftTLASystem.self,
                                      inputs: ids.map { .add(id: $0) } + ids.map { .poke(id: $0) })
        #expect(graph.states.count == 81)
        #expect(graph.edges.count == 198)
        #expect(graph.unaccepted.isEmpty && graph.stuck.isEmpty && graph.overfilled.isEmpty)
    }

    /// An answer to a removed copy is retired, and dropped when it leaves the service's outbox: TLC 339 states, and no
    /// refused message.
    @Test func anAnswerToARemovedCopyGoesToNoOne() throws {
        let ids = [MemberID<M_PNA>(number: 1), MemberID<M_PNA>(number: 2)]
        let graph = try Self.explored(H_Ask._SwiftTLASystem.self,
                                      inputs: ids.map { .add(id: $0) } + ids.map { .cycle(id: $0) })
        #expect(graph.states.count == 339)
        #expect(graph.unaccepted.isEmpty, "\(graph.unaccepted.count) refused messages")
    }

    /// A circle of room waits is a refused message, as TLC's NoUnacceptedMessage finds it, and not a quiet end: TLC 72
    /// states, 216 edges.
    @Test func aCircleOfRoomWaitsIsAFinding() throws {
        let ids = [MemberID<M_NNN>(number: 1), MemberID<M_NNN>(number: 2)]
        let graph = try Self.explored(G_PingT._SwiftTLASystem.self,
                                      inputs: [.tick] + ids.map { .add(id: $0) } + ids.map { .poke(id: $0) })
        #expect(graph.states.count == 72)
        #expect(graph.edges.count == 216)
        #expect(!graph.unaccepted.isEmpty, "The composer passed a wait no step can end")
    }
}
