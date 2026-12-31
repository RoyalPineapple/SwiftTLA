@testable import SwiftTLA
import SwiftTLAMacros
import Testing

/// A step waits for room for the most it can send over all its branches, as the runtime and the TLA+ export do. Each
/// count is TLC's count of the model's export.
@Suite("A step whose branches send different counts waits for room for the most")
struct UnevenSendTests {
    /// Room checked per send would give 11: a quiet press while the ring waits.
    @Test func quietPressWaitsForRoom() throws {
        let graph = try CompiledShape(_CheckedSubject<UnevenDesk>.self, "UnevenDesk").graph(nil)
        #expect(graph.states.count == 10)
        #expect(graph.edgeCount == 9)
    }

    /// A send through `self.$bell` is counted like one through `$bell`.
    @Test func sendThroughSelfIsCounted() throws {
        let graph = try CompiledShape(_CheckedSubject<SelfSendDesk>.self, "SelfSendDesk").graph(nil)
        #expect(graph.states.count == 9)
    }

    /// The action is counted, not the helper that shares its name.
    @Test func actionIsCountedNotItsNamesake() throws {
        let graph = try CompiledShape(_CheckedSubject<ShadowedStepDesk>.self, "ShadowedStepDesk").graph(nil)
        #expect(graph.states.count == 9)
    }

    /// The action is found when its attribute names its module.
    @Test func actionWithModuleAttributeIsCounted() throws {
        let graph = try CompiledShape(_CheckedSubject<ModuleAttributeDesk>.self, "ModuleAttributeDesk").graph(nil)
        #expect(graph.states.count == 9)
    }

    /// The action is found when its name is in backticks.
    @Test func actionInBackticksIsCounted() throws {
        let graph = try CompiledShape(_CheckedSubject<BacktickStepDesk>.self, "BacktickStepDesk").graph(nil)
        #expect(graph.states.count == 9)
    }
}
