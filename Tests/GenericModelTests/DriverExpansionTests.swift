@testable import GenericModelFixtures
@testable import SwiftTLA
import Testing

@Suite("A driver written as the macro would expand it, checked through the composer")
struct DriverExpansionTests {
    @Test("Driver<FadingBell> has BellDriver's 12 states, as SwiftTLA and TLC count them")
    func drivenBellHasTheDriversStates() throws {
        let driver = Driver(FadingBell(), capacity: 1)
        let composition = try #require(LinkedComposition(composing: driver, inputs: [.send(FadingBell._linkedInput(.ring))]))
        let graph = composition.explore()
        #expect(graph.states.count == 12)
        #expect(graph.unaccepted.isEmpty && graph.stuck.isEmpty)
    }

    @Test("The macro's AuthoredDriver<FadingBell> has TLC's whole graph of DrivenBell")
    func authoredDriverHasTheExportsGraph() throws {
        let graph = try #require(LinkedComposition(
            composing: AuthoredDriver(model: FadingBell()), inputs: [.send(FadingBell._linkedInput(.ring))])).explore()
        func state(_ index: Int) -> DrivenState {
            guard let keyed = graph.states[index].values[0].base as? LinkedKeyed<AuthoredDriver<FadingBell>> else {
                preconditionFailure("The composition holds the driver.")
            }
            return DrivenState(keyed.value.model.rings, keyed.value.model.faded, keyed.value.inbox.count)
        }
        let edges = Set(graph.edges.map { DrivenEdge(state($0.from), $0.step, state($0.to)) })
        #expect(Set(graph.states.indices.map(state)) == Set(DrivenBellTLC.edges.flatMap { [$0.from, $0.to] }))
        #expect(edges == DrivenBellTLC.edges, "\(edges.subtracting(DrivenBellTLC.edges)) \(DrivenBellTLC.edges.subtracting(edges))")
    }

    @Test("a third ring, which the bell refuses, stays in the inbox with no step left, as TLC's deadlock shows")
    func aRefusedRingIsStuckInTheInbox() throws {
        let graph = try #require(LinkedComposition(
            composing: AuthoredDriver(model: FadingBell()), inputs: [.send(FadingBell._linkedInput(.ring))])).explore()
        let ends = Set(graph.states.indices.filter { state in !graph.edges.contains { $0.from == state } })
        let driver = graph.states[try #require(ends.first)].values[0].base as? LinkedKeyed<AuthoredDriver<FadingBell>>
        #expect(ends.count == 1)
        #expect(driver?.value.model.rings == 2 && driver?.value.model.faded == 2 && driver?.value.inbox.count == 1)
    }

    @Test("the driver takes a message while its model still has turns: it runs them itself")
    func aDriverTakesMessagesAtAnyTime() {
        #expect(!AuthoredDriver<FadingBell>._holdsActions(.own(0)))
    }

    @Test("frontIsAccepted fails exactly where a third ring waits, as TLC's invariant check on DrivenBell does")
    func frontIsAcceptedCatchesTheRefusedRing() throws {
        let graph = try #require(LinkedComposition(
            composing: AuthoredDriver(model: FadingBell()), inputs: [.send(FadingBell._linkedInput(.ring))])).explore()
        let failing = Set(graph.states.compactMap { state -> DrivenState? in
            guard let keyed = state.values[0].base as? LinkedKeyed<AuthoredDriver<FadingBell>> else { return nil }
            let driver = keyed.value
            return driver.frontIsAccepted ? nil : DrivenState(driver.model.rings, driver.model.faded, driver.inbox.count)
        })
        #expect(failing == [DrivenState(2, 0, 1), DrivenState(2, 1, 1), DrivenState(2, 2, 1)])
    }
}
