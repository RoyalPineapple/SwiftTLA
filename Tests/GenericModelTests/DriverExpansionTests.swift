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
}
