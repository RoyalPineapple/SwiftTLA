import PortTestScope
import PortRegistry
import UpstreamPorts
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct ForkOrderingTests {
    @Test("Odd seats start on the left and even seats start on the right")
    func firstFork() throws {
        var table = try #require(ForkOrderingChecks.standard.request.initialMachines().first)
        #expect(Set(try table.successors().map { $0.action }) == [
            .takeLeft(seat: 1), .takeRight(seat: 2), .takeLeft(seat: 3),
            .takeRight(seat: 4), .takeLeft(seat: 5)
        ])
        try table.send(.takeLeft(seat: 5))
        try table.send(.takeRight(seat: 5))
        #expect(table.state.held[5] == [1, 5])
        #expect(try table.successors(for: .takeLeft(seat: 1)).isEmpty)
        try table.send(.release(seat: 5))
        #expect(table.state.available == [1, 2, 3, 4, 5])
    }

    @Test("The animation keeps all fork transitions and selects no named claims")
    @MainActor
    func directModel() throws {
        let standard = try NativeScenarioRun(ForkOrderingChecks.standard.request, maximumStates: 58)
        let animation = try NativeScenarioRun(ForkOrderingChecks.animation.request, maximumStates: 58)
        try standard.validateExpectations()
        try animation.validateExpectations()
        let graph = try #require(standard.native.graph).graph
        #expect(graph.states.count == 58)
        #expect(graph.edges.count == 173)
        #expect(animation.native.graph?.graph == graph)
        #expect(animation.native.checks.properties.isEmpty)
        #expect(standard.native.checks.properties["NoStarvation"] == .satisfied)
        #expect(standard.native.checks.properties["NoLivelock"] == .satisfied)
    }
}
