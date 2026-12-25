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

    @Test("The macro's AuthoredDriver<FadingBell> has the same 12 states, with the same edges")
    func authoredDriverMatchesTheHandWrittenOne() throws {
        let byHand = try #require(LinkedComposition(
            composing: Driver(FadingBell(), capacity: 1), inputs: [.send(FadingBell._linkedInput(.ring))])).explore()
        let authored = try #require(LinkedComposition(
            composing: AuthoredDriver(model: FadingBell()), inputs: [.send(FadingBell._linkedInput(.ring))])).explore()
        #expect(authored.states.count == 12)
        #expect(authored.unaccepted.isEmpty && authored.stuck.isEmpty)
        #expect(authored.edges.count == byHand.edges.count)
    }
}
