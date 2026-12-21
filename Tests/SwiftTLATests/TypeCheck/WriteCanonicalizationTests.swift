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

    @Test("Reassociating a scheduled choice changes the identity of its failure arms")
    func reassociatedWriteArms() throws {
        let first = AlgorithmStatementModel.set(target: .root("result"),
            value: .integerDivide(.int(1), .variable("divisor")))
        let second = AlgorithmStatementModel.set(target: .root("result"), value: .int(2))
        let third = AlgorithmStatementModel.set(target: .root("result"), value: .int(3))
        func compile(_ alternatives: AlgorithmStatementModel) throws -> IRProgram {
            var spec = TLASpec(name: "WriteArmIdentity", variables: [
                .init(name: "result", initial: .int(0)), .init(name: "divisor", initial: .int(0))
            ], actions: [], invariants: [])
            spec.sourceAtomicSteps = [.init(model: .init(label: .init(name: "pick"), statements: [alternatives]))]
            return try Pipeline.typedIR(Pipeline.lower(spec), types: SourceTypeResolver())
        }

        let left = try compile(.either([.either([first], [second])], [third]))
        let right = try compile(.either([first], [.either([second], [third])]))
        #expect(left.identity != right.identity)
        let groupedLeft = """
            if route < 2 {
                if route == 0 { result = 1 / divisor } else { result = 2 }
            } else {
                result = 3
            }
            """
        let groupedRight = """
            if route == 0 {
                result = 1 / divisor
            } else {
                if route == 1 { result = 2 } else { result = 3 }
            }
            """
        for (body, arm, otherArm) in [(groupedLeft, "<<0, 0>>", "<<0>>"), (groupedRight, "<<0>>", "<<0, 0>>")] {
            let source = """
                @TLAModel
                struct WriteArmIdentity {
                    private(set) var result = 0
                    private(set) var divisor = 0
                    @Action mutating func pick() throws {
                        let route = try #oneOf(0...2)
                        \(body)
                    }
                }
                """
            let turn = try CheckedTurn(source: source, declaration: "WriteArmIdentity")
            let history = try turn.definition(turn.choiceFailures("pick"))
            #expect(history.contains("branch |-> \(arm), site |-> 0, target |-> 0"))
            #expect(!history.contains("branch |-> \(otherArm), site |-> "))
            #expect(history.contains(#"payload |-> <<"divisionByZero", <<divisor>>>>"#))
        }
    }

    @Test("A Boolean guard's equivalent grouping retains the linear scheduled write identity")
    func linearWritePreservesGuardNormalization() throws {
        func compile(_ guardCondition: StateExpr) throws -> IRProgram {
            let fields: [NamedVar] = ["ready", "left", "right"].map { .init(name: $0, initial: .bool(true)) }
            var spec = TLASpec(name: "LinearWriteGuardIdentity", variables: fields + [
                .init(name: "result", initial: .int(0)), .init(name: "divisor", initial: .int(0))
            ], actions: [], invariants: [])
            spec.sourceAtomicSteps = [.init(model: .init(label: .init(name: "pick"), statements: [
                .when(guardCondition),
                .set(target: .root("result"), value: .integerDivide(.int(1), .variable("divisor")))
            ]))]
            return try Pipeline.typedIR(Pipeline.lower(spec), types: SourceTypeResolver())
        }

        let ready = StateExpr.variable("ready"), left = StateExpr.variable("left"), right = StateExpr.variable("right")
        let factored = try compile(.and(ready, .or(left, right)))
        let distributed = try compile(.or(.and(ready, left), .and(ready, right)))
        #expect(factored.identity == distributed.identity)

        for condition in ["ready && (left || right)", "(ready && left) || (ready && right)"] {
            let source = """
                @TLAModel
                struct LinearWriteGuardIdentity {
                    private(set) var ready = true
                    private(set) var left = true
                    private(set) var right = true
                    private(set) var result = 0
                    private(set) var divisor = 0
                    @Action mutating func pick() throws {
                        try #when(\(condition))
                        result = 1 / divisor
                    }
                }
                """
            let turn = try CheckedTurn(source: source, declaration: "LinearWriteGuardIdentity")
            let sites = try turn.definition(turn.sites("pick"))
            #expect(sites.contains("branch |-> <<>>, site |-> 0, target |-> 3"))
            #expect(try turn.definition(turn.failure("pick")) == #"<<"divisionByZero", <<divisor>>>>"#)
        }
    }

    @Test("Reassociating an unscheduled disjunction preserves its transition identity")
    func relationalDisjunctionIdentity() throws {
        let choices = (1...3).map { ActionExpr.assign(.named("result"), .int($0)) }
        func compile(_ body: ActionExpr) throws -> LoweredModule {
            try TLASpec(name: "RelationalChoiceIdentity", variables: [.init(name: "result", initial: .int(0))],
                        actions: [.init(name: "pick", body: body)], invariants: []).compile()
        }

        let left = try compile(.or(.or(choices[0], choices[1]), choices[2]))
        let right = try compile(.or(choices[0], .or(choices[1], choices[2])))
        #expect(left.identity == right.identity)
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
