import SwiftTLA
import Testing
@testable import SwiftTLACompiler

@Suite struct WriteCanonicalizationTests {
    @Test("An overwritten target changes both action keys and the reached failure prefix while leaving the terminal equal")
    func overwrittenTarget() throws {
        let x = ordinaryStep(firstTarget: "x")
        let z = ordinaryStep(firstTarget: "z")
        let fields: [NamedVar] = ["x", "y", "z"].map { .init(name: $0, initial: .int(0)) }
        let roots = Set(fields.map(\.name))
        let original = try AlgorithmLowerer.lowerAtomicStep(x, avoiding: roots).action
        let moved = try AlgorithmLowerer.lowerAtomicStep(z, avoiding: roots).action
        let renamed = try AlgorithmLowerer.lowerAtomicStep(x, avoiding: roots.union(["__atomic_0"])).action
        try checkActionKeys(original, moved: moved, renamed: renamed, bindings: ["delta"], targets: ["x", "x", "y", "x", "z"])

        for (step, targets) in [(x, ["x", "x", "y"]), (z, ["z", "x", "y"])] {
            var specification = TLASpec(name: "WriteTargets", variables: fields, actions: [], invariants: [])
            specification.sourceAtomicSteps = [step]
            let program = try Pipeline.typedIR(Pipeline.lower(specification), types: SourceTypeResolver())
            let action = try #require(program.behavior.actions.first)
            var current = action.body
            var bindings: [(binder: BinderID, target: VariableID)] = []
            while case .define(.write(let binder, let target, _), _, let next) = current {
                bindings.append((binder, target))
                current = next
            }
            let expectedIDs = try (targets + ["x", "z"]).map { name in
                try #require(program.layout.variables.first { $0.declaration.name == name }).id
            }
            #expect(bindings.map(\.target) == expectedIDs)
            #expect(Set(bindings.map(\.binder)).count == 5)
        }
    }

    @Test("Direct scalar copies keep overwritten targets in both action keys under binder renaming")
    func directCopyTarget() throws {
        let roots: Set<String> = ["first", "second", "x", "y", "z"]
        func lower(firstTarget: String, reserving extra: Set<String> = []) throws -> ActionExpr {
            let step = AlgorithmStepModel(label: .init(name: "copy"), statements: [
                .set(target: .root(firstTarget), value: .variable("first")),
                .set(target: .root("x"), value: .variable("second")),
                .set(target: .root("y"), value: .variable("x")),
                .set(target: .root("x"), value: .variable("y")),
                .set(target: .root("z"), value: .variable("first"))
            ])
            let algorithm = AlgorithmModel(name: "WriteCopies", components: [.step(step)])
            let resolved = algorithm.resolvingAtomicSteps(enclosingStateNames: roots.union(extra), enclosingIntRoots: roots)
            let lowered = AlgorithmLowerer.lower(resolved, processNames: [], enclosingStateNames: roots)
            return try #require(lowered.actions.first { $0.name == "copy" }).body
        }
        try checkActionKeys(lower(firstTarget: "x"), moved: lower(firstTarget: "z"),
            renamed: lower(firstTarget: "x", reserving: ["__atomic_0"]),
            bindings: [], targets: ["x", "x", "y", "x", "z"])
    }

    private func ordinaryStep(firstTarget: String) -> AtomicStep {
        let statements: [AlgorithmStatementModel] = [
            .set(target: .root(firstTarget), value: .int(1)),
            .set(target: .root("x"), value: .int(1)),
            .set(target: .root("y"), value: .variable("x")),
            .set(target: .root("x"), value: .add(.variable("y"), .variable("delta"))),
            .set(target: .root("z"), value: .int(0))
        ]
        return .init(model: .init(label: .init(name: "advance"), statements: statements),
            bindings: [.init(name: "delta", values: [.int(1), .int(Int.max)])])
    }

    private func checkActionKeys(
        _ original: ActionExpr, moved: ActionExpr, renamed: ActionExpr, bindings: [String], targets: [String]
    ) throws {
        let baseline = writeDefinitions(in: original)
        let substituted = writeDefinitions(in: moved)
        let alphaRenamed = writeDefinitions(in: renamed)
        #expect(baseline.definitions.map(\.role.writeTarget) == targets.map(Optional.some))
        #expect(substituted.definitions.map(\.role.writeTarget) == (["z"] + targets.dropFirst()).map(Optional.some))
        #expect(baseline.definitions.map(\.role.name) == substituted.definitions.map(\.role.name))
        #expect(baseline.definitions.map(\.rhs) == substituted.definitions.map(\.rhs))
        #expect(baseline.terminal == substituted.terminal)
        #expect(alphaRenamed.definitions.map(\.role.writeTarget) == baseline.definitions.map(\.role.writeTarget))
        #expect(alphaRenamed.definitions.map(\.role.name) != baseline.definitions.map(\.role.name))
        for preserve in [false, true] {
            let before = alphaKey(original, bindingNames: bindings, preservingEvaluation: preserve)
            #expect(before == alphaKey(renamed, bindingNames: bindings, preservingEvaluation: preserve))
            #expect(before != alphaKey(moved, bindingNames: bindings, preservingEvaluation: preserve))
        }
    }

    private func writeDefinitions(in action: ActionExpr) -> (definitions: [(role: ActionDefinition, rhs: StateExpr)], terminal: ActionExpr) {
        var terminal = action
        if case .and(.guard_, let scoped) = terminal { terminal = scoped }
        var definitions: [(ActionDefinition, StateExpr)] = []
        while case .define(let role, let rhs, let next) = terminal {
            definitions.append((role, rhs))
            terminal = next
        }
        return (definitions, terminal)
    }
}
