import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite(.serialized)
struct LivenessConformanceTests {
    @Test("leads-to excludes fair cycles unreachable after its trigger")
    func leadsToSkipsUnreachableFairCycles() throws {
        let cycle = 3..<1003
        var transitions: [Int: [GraphEdge<Int, Int>]] = [
            0: [.init(source: 0, action: 0, target: 1), .init(source: 0, action: 0, target: 3)],
            1: [.init(source: 1, action: 1, target: 2)],
            2: [.init(source: 2, action: 0, target: 2)],
        ]
        for state in cycle {
            transitions[state] = [.init(source: state, action: 1,
                                        target: state == cycle.last! ? cycle.first! : state + 1)]
        }
        let checker = TemporalGraphAdapter<Int, Int, Int>(
            states: Set(0..<1003), transitions: transitions,
            fairness: [(scope: 1, isStrong: false)],
            matches: { action, scope in action == scope },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let started = ContinuousClock.now
        let result = try checker.analyze(
            .leadsTo({ source, _ in source == 1 }, { source, _ in source == 2 }),
            initialStates: [0], renderScope: { String($0) })
        #expect(result.status == .satisfied)
        #expect(result.witness == nil)
        #expect(ContinuousClock.now - started < .seconds(10))
    }

    private func action(_ name: String) -> NamedAction {
        NamedAction(name: name, body: .guard_(true))
    }

    private func predicate(_ value: Int) -> StateExpr {
        .equal(.variable("x"), .value(.int(value)))
    }

    @Test("compilation binds each fairness condition to a declared action")
    func fairnessRequiresDeclaredAction() {
        let spec = TLASpec(
            name: "FairnessBinding",
            variables: [NamedVar(name: "x", initial: .int(0))],
            actions: [action("known")],
            invariants: [],
            fairness: [.weakFairness("missing")]
        )
        do {
            _ = try spec.compile()
            Issue.record("Expected fairness binding to fail")
        } catch let error as CompilationDiagnostic {
            #expect(error.code == .unknownReference)
            #expect(error.path == "fairness[0].action")
            #expect(error.actual == "unresolved action 'missing'")
        } catch {
            Issue.record("Expected a compilation diagnostic, got \(error)")
        }
    }

    @Test("compiled fairness retains an action identity")
    func compiledFairnessUsesBoundAction() throws {
        let spec = TLASpec(
            name: "FairnessIdentity",
            variables: [NamedVar(name: "x", initial: .int(0))],
            actions: [action("advance")],
            invariants: [],
            fairness: [.weakFairness("advance")]
        )

        let compilation = try spec.compile()
        guard case .action(let action) = try #require(compilation.semantics.behavior.fairness.first).scope else {
            Issue.record("Expected fairness to bind an action identity")
            return
        }
        #expect(action == compilation.semantics.behavior.actions[0].id)
    }
}
