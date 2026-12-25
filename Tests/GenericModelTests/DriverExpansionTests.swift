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

    @Test("The macro's AuthoredDriver<FadingBell> has the 8 states TLC finds in the gate's DrivenBell export")
    func authoredDriverMatchesTheGatesExport() throws {
        let authored = try #require(LinkedComposition(
            composing: AuthoredDriver(model: FadingBell()), inputs: [.send(FadingBell._linkedInput(.ring))])).explore()
        // TLC on DrivenBell.tla (typealias DrivenBell = AuthoredDriver<FadingBell>): 8 distinct states. Inputs wait
        // until the bell has no turn, as for every model of owned members, so a ring is never sent while one fades.
        #expect(authored.states.count == 8)
    }
}
