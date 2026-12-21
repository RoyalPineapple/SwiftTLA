import Testing
import UpstreamParity
@testable import SwiftTLA

struct ScopedReachabilityTests {
    @Test("scoped reachability requires one coherent all-member witness")
    func checksOneState() throws {
        let scenarios = try ScopedReachabilityClaims.scenarios()
        let graph = try scenarios[0].explore(maximumStates: 20)
        #expect(graph.reachabilityResults[.AllOwn] == .unreachable)
        guard case .reached(let state) = graph.reachabilityResults[.AllVisited] else {
            Issue.record("Expected a shared execution visiting both members")
            return
        }
        let trace = try graph.trace(to: state)
        #expect(trace.count == 3)
        #expect(Set(trace.dropFirst().map { $0.state.state.owner }) == [0, 1])
        for scenario in scenarios {
            let run = try NativeScenarioRun(scenario, maximumStates: 20)
            try run.validateExpectations()
            let rendered = try renderCorpusValidation(scenario)
            #expect(rendered.tlaBundle.tla.contains(#"AllOwn == \A member3 \in members : owner = member3"#))
            #expect(rendered.tlaBundle.tla.contains(#"AllVisited == \A member4 \in members : visited[member4]"#))
            #expect(rendered.tlaBundle.tla.contains("AllOwn_unreached == ~AllOwn"))
            #expect(rendered.tlaBundle.tla.contains("AllVisited_unreached == ~AllVisited"))
            #expect(try normalizedMemberDefinition("AllOwn", in: rendered.tlaBundle.tla)
                == "AllOwn == \\A _process \\in members : owner = _process")
            #expect(try normalizedMemberDefinition("AllVisited", in: rendered.tlaBundle.tla)
                == "AllVisited == \\A _process \\in members : visited[_process]")
            for name in rendered.reachabilityNames {
                let probe = rendered.violationOperator(for: name)
                let selected = try rendered.tlaBundle(checking: [name], checkDeadlock: false)
                #expect(selected.cfg.contains("INVARIANT \(probe)\n"))
                #expect(selected.tla.contains("\(probe) == ~\(name)\n"))
            }
            #expect(rendered.reachabilityNames == (scenario.name == "Selected"
                ? ["AllVisited"] : ["AllOwn", "AllVisited", "EitherOwns", "Initial"]))
        }
        let selected = try scenarios[2].explore(maximumStates: 20)
        #expect(try NativeScenarioRun(scenarios[2], maximumStates: 20).native.graph
            == NativeScenarioRun(scenarios[0], maximumStates: 20).native.graph)
        #expect(Set(selected.reachabilityResults.keys) == [.AllVisited])
        let empty = try scenarios[1].explore(maximumStates: 20)
        for result in empty.reachabilityResults.values {
            guard case .reached(let witness) = result else {
                Issue.record("An empty population has a vacuously true state predicate")
                continue
            }
            #expect(try empty.trace(to: witness).count == 1)
        }
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try scenarios[0].explore(maximumStates: 1)
        }
    }

    @Test("Swift rejects non-Boolean and undefined reachability declarations")
    func rejectsInvalidSwiftUsage() throws {
        let build = try buildExternalConsumer("InvalidModelProperty")
        #expect(build.status != 0)
        let errors = build.output.split(separator: "\n").filter { $0.contains(": error:") }
        for line in [37, 44] {
            #expect(errors.contains { $0.contains("InvalidModelProperty.swift:\(line):") },
                "Missing reachability rejection: \(errors.joined(separator: "\n"))")
        }
    }
}
