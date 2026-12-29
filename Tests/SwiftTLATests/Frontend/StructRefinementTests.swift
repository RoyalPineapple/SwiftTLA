@testable import CheckFixtures
import UpstreamParity
import SwiftSyntax
import Foundation
import enum SwiftTLAGateCore.Gate
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Computed state projections link the generated machine and the exported instance")
struct StructRefinementTests {
    @Test("An invisible read preserves steps but cannot guarantee the target's weak fairness")
    func progressAndSteps() throws {
        let run = CheckRequest<DelayedCounter.Machine>("Delayed", checking: [.Steps],
            expectingViolations: [.progress, .Wrong], deadlock: nil)
        let graph = try run.explore(maximumStates: 6)
        #expect(graph.transitions.count == 5)
        guard case .satisfied = graph.refinementVerdict(for: .Steps),
              case .fairness? = graph.refinementFailures[.progress],
              case .transition(let from, let action, let to)? = graph.refinementFailures[.Wrong] else {
            Issue.record("Expected an unfair stutter and a distinct invalid mapped transition")
            return
        }
        #expect(from.state.count == 0 && action == .write && to.state.count == 1)
        let file = "../CheckFixtures/StructRefinementFixtures.swift"
        let source = try String(contentsOf: testSourceFile(file), encoding: .utf8)
        let declaration = try CompiledModel.sourceDeclaration(in: source, named: "DelayedCounter")
        let unlinked = Gate.check(source: declaration.description, file: file)
        #expect(unlinked.models.isEmpty)
        #expect(unlinked.diagnostics.contains { $0.message.contains("`UnitCounter` is not a `@TLAModel`") })
        let text = try checkedScenario(run, in: file).tlaBundle.tla
        #expect(text.contains("INSTANCE UnitCounter"))
        #expect(text.contains("Steps ==") && text.contains("Wrong =="))
    }

    @Test("The Swift property and its native projection agree after a concrete step")
    func fullInitializer() throws {
        var source = ConfiguredProjection(bound: 3)
        try source.tick()
        let mapped = source.bounded
        #expect(mapped.limit == 3)
        #expect(mapped.value == 1)
        let machine = try ConfiguredProjection.Machine.makeMachine(configuration: .init(bound: 3))
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 5)
        guard case .satisfied = graph.refinementVerdict(for: .Bound) else {
            Issue.record("The native projection must preserve the configured limit")
            return
        }
    }

    @Test("A configured projection binds the abstract limit separately from the mapped value")
    func configured() throws {
        let run = CheckRequest<ConfiguredProjection.Machine>("Configured",
            configuration: .init(bound: 3), checking: [.Bound], deadlock: nil)
        let graph = try run.explore(maximumStates: 5)
        #expect(graph.transitions.count == 4)
        guard case .satisfied = graph.refinementVerdict(for: .Bound) else {
            Issue.record("The projected steps must be legal for the configured target")
            return
        }
        let text = try checkedScenario(run, in: "../CheckFixtures/StructRefinementFixtures.swift").tlaBundle.tla
        #expect(text.contains("INSTANCE BoundedUnitCounter"))
    }

    @Test("Each projection constructs its declared destination, including execution control")
    func completeAndPublicProjections() throws {
        let run = CheckRequest<MixedProjectionCounter.Machine>("Mixed", checking: [.Plain, .Phased],
            expectingViolations: [.OmittedRead], deadlock: nil)
        let graph = try run.explore(maximumStates: 6)
        guard case .satisfied = graph.refinementVerdict(for: .Plain),
              case .satisfied = graph.refinementVerdict(for: .Phased),
              case .transition? = graph.refinementFailures[.OmittedRead] else {
            Issue.record("Dropping the read must invalidate only the control-sensitive projection")
            return
        }
    }

    @Test("Refinement maps distinct authored payload enums including their values")
    func taggedRefinement() throws {
        let run = CheckRequest<TaggedRefinementSource.Machine>("Tagged", checking: [.Mapped], deadlock: nil)
        let graph = try run.explore(maximumStates: 3)
        #expect(graph.transitions.count == 2)
        guard case .satisfied = graph.refinementVerdict(for: .Mapped) else {
            Issue.record("The tagged message refinement did not hold")
            return
        }
    }

    @Test("A refinement constructs its declared model directly", arguments: [
        "UnitCounter { OtherCounter(count: n) }",
        "UnitCounter.State { .init(count: n) }",
        "UnitCounter.Machine.RefinementState { .init(count: n) }",
        "(configuration: Target.Configuration, state: Target.State) { (configuration: .init(limit: 1), state: .init(count: n)) }"
    ])
    func rejectsWrongTarget(_ projection: String) {
        let source = """
        @TLAModel struct Bad {
            private(set) var n = 0
            @TLAName("Advance") @Action mutating func advance() { n += 1 }
            @Refinement var unit: \(projection)
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Bad")
            Issue.record("Accepted a refinement that did not construct its target directly: \(projection)")
        } catch {
            #expect(String(describing: error).contains("Construct the declared refinement type"))
        }
    }
}
