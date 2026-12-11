import SwiftTLACompilerSupport
import Foundation
import Testing
@testable import UpstreamParity
import SwiftParser
import SwiftBasicFormat
import SwiftSyntax
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

@Suite("Generated atomic update proof input")
struct GeneratedAtomicUpdateProofTests {
    @Test("A shared Boolean survives overflow before conditional selection")
    func sharedConditionalWriteSelectsOrStops() throws {
        let owner = packageRoot().appendingPathComponent(
            "Sources/UpstreamParity/ValidationModels/GeneratedScalarConditionalProofModel.swift")
        let original = try String(contentsOf: owner, encoding: .utf8)
        let originalName = "GeneratedScalarConditionalProofModel"
        let modelName = "GeneratedScalarConditionalSharedPrefixProofModel"
        try #require(original.components(separatedBy: originalName).count == 3)
        let authored = original.replacingOccurrences(of: originalName, with: modelName)
        let prefix = "If(state.left < state.right) {"
        let field = "var selected: Bool = false"
        let trueWrite = "Assign(state.selected, to: true)"
        let falseWrite = "Assign(state.selected, to: false)"
        for marker in [prefix, field, trueWrite, falseWrite] {
            try #require(authored.components(separatedBy: marker).count == 2)
        }
        let variant = authored
            .replacingOccurrences(of: field, with: """
                \(field)
                package var increment: Int
                """)
            .replacingOccurrences(of: "left: .oneOf(SetExpr<Int>.literal(2, 4)))",
                with: "left: .oneOf(SetExpr<Int>.literal(2, 4)), increment: .oneOf(SetExpr<Int>.literal(-2, 0, 9223372036854775807)))")
            .replacingOccurrences(of: trueWrite, with: """
                Assign(state.right, to: 9223372036854775807 + state.right)
                \(trueWrite)
                """)
            .replacingOccurrences(of: falseWrite, with: """
                Assign(state.right, to: 4)
                Assign(state.right, to: state.right)
                \(falseWrite)
                """)
            .replacingOccurrences(of: prefix, with: """
                Assign(state.selected, to: true)
                Assign(state.right, to: 3)
                Assign(state.left, to: state.left + state.increment)
                \(prefix)
                """)
        let declaration = try #require(Parser.parse(source: variant).statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == modelName })
        let compilation = try TLASpecVerifier.parseAndVerify(declaration)
        let program = compilation.program
        let module = try SwiftNativeCompiler.artifacts(for: compilation).tla
        let action = try #require(program.behavior.actions.first)
        let name = "__SwiftTLAActionFailureHistory\(action.id.ordinal) == "
        let histories = module.renderedModuleSource.split(separator: "\n").filter { $0.hasPrefix(name) }
        try #require(histories.count == 1)
        let history = String(try #require(histories.first))
        #expect(history.components(separatedBy: "branch |-> <<>>").count == 2)
        #expect(history.components(separatedBy: "branch |-> 0").count == 2)
        #expect(!history.contains("branch |-> 1"))

        let client = try runExternalGeneratedConsumer(variant + #"""

        @main struct ObserveSharedConditionalWrite {
            static func main() throws {
                let models = try \#(modelName).Machine.initialMachines()
                for increment in [-2, 0, Int.max] {
                    guard let machine = models.first(where: { $0.state.left == 4 && $0.state.increment == increment })
                    else { fatalError("Missing authored initial state") }
                    var attempted = machine
                    if increment == 0 {
                        let transitionBefore = attempted.state
                        try attempted.send(.choose)
                        guard transitionBefore == machine.state,
                              attempted.state.left == 4,
                              attempted.state.right == 4, !attempted.state.selected
                        else { fatalError("The false arm did not commit its updates") }
                        continue
                    }
                    let prefix = increment == Int.max
                    let reason = NativeMachineEvaluationError.integerOverflow(.addition,
                        operands: prefix ? [4, Int.max] : [Int.max, 3])
                    let expectedLocation: NativeAlternativeFailure.Location = prefix ? .sharedPrefix : .arm(0)
                    let outcome = try MachineValidator.run(initialMachines: [machine], maximumStates: 1,
                        checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
                    guard let history = outcome.orderedActionFailureHistory, history.count == 1,
                          let failure = history.first?.failure, outcome.edges == 0,
                          outcome.completion == .evaluationFailure(reason), outcome.firstEvaluationFailure == reason,
                          failure.action == 0, failure.reason == reason, failure.location == expectedLocation,
                          failure.target == (prefix ? 0 : 1),
                          failure.before.map(\.binding).elementsEqual((failure.site - failure.before.count)..<failure.site),
                          failure.before.map(\.target) == (prefix ? [2, 1] : [2, 1, 0]),
                          failure.before.map(\.value) == (prefix ? [.bool(true), .int(3)] : [.bool(true), .int(3), .int(2)])
                    else { fatalError("Unexpected local failure observation") }
                    do {
                        try attempted.send(.choose)
                        fatalError("A failed action returned a successor")
                    } catch let error as NativeMachineEvaluationError {
                        guard error == reason, attempted.state == machine.state
                        else { fatalError("A failed action changed the machine or error") }
                    }
                }
            }
        }
        """#, packageInternal: true)
        try #require(client.status == 0, Comment(rawValue: client.output))
    }

    @Test("Conditional overflow retains an unread Boolean in the preceding writes")
    func conditionalOverflowKeepsBooleanPrefix() throws {
        let machine = try #require(try GeneratedMixedPrefixOverflowModel.Machine.initialMachines().first)
        let reason = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
        let outcome = try MachineValidator.run(initialMachines: [machine], maximumStates: 1,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
        #expect(outcome.edges == 0)
        #expect(outcome.completion == .evaluationFailure(reason))
        let history = try #require(outcome.orderedActionFailureHistory)
        try #require(history.count == 1)
        let event = try #require(history.first).failure
        #expect(event.reason == reason)
        #expect(event.location == .arm(0))
        #expect(event.target == 0)
        #expect(event.before.map(\.target) == [0, 1])
        #expect(event.before.map(\.value) == [.int(7), .bool(true)])

        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(GeneratedMixedPrefixOverflowModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift")))
        let rendered = try program.renderModule()
        let tla = try compiledFixture(GeneratedMixedPrefixOverflowModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").render().tlaBundle.root.tla
        #expect(tla == rendered.renderedModuleSource)

        let compilation = try MacroCompilation(typeName: "GeneratedMixedPrefixOverflowModel", program: program)
        var emitter = NativeSwiftEmitter(model: compilation)
        _ = try emitter.machineMembers().map(\.description).joined(separator: "\n")
    }

    @Test("Nested alternatives retain both reached failures with their own mixed prefixes")
    func nestedAlternativesKeepSeparateFailureHistories() throws {
        let fixture = packageRoot().appendingPathComponent(
            "Sources/UpstreamParity/ValidationModels/GeneratedScalarConditionalProofModel.swift")
        let original = try String(contentsOf: fixture, encoding: .utf8)
        let model = "GeneratedNestedAlternativeOverflowModel"
        let firstWrite = "Assign(state.selected, to: true)"
        try #require(original.components(separatedBy: firstWrite).count == 2)
        let selected = "var selected: Bool = false"
        try #require(original.components(separatedBy: selected).count == 2)
        let authored = original
            .replacingOccurrences(of: "GeneratedScalarConditionalProofModel", with: model)
            .replacingOccurrences(of: selected, with: selected + "\n        package var increment: Int")
            .replacingOccurrences(of: "left: .oneOf(SetExpr<Int>.literal(2, 4)))",
                with: "left: .value(2), increment: .oneOf(SetExpr<Int>.literal(1, 2)))")
            .replacingOccurrences(of: firstWrite, with: """
                Either {
                    Assign(state.selected, to: true)
                    Assign(state.left, to: 7)
                    Guard(state.increment == 1)
                    Assign(state.right, to: 9223372036854775807 + state.increment)
                } or: {
                    Assign(state.left, to: 9)
                    Assign(state.selected, to: false)
                    Guard(state.increment == 1)
                    Assign(state.right, to: 9223372036854775807 + state.increment)
                }
                """)
        let declaration = try #require(Parser.parse(source: authored).statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first)
        let compilation = try TLASpecVerifier.parseAndVerify(declaration)
        let program = compilation.program
        let rendered = try program.renderModule()
        let action = try #require(program.behavior.actions.first)
        let name = "__SwiftTLAActionFailureHistory\(action.id.ordinal)"
        let module = rendered.renderedModuleSource
        let history = String(try #require(module.split(separator: "\n").first { $0.hasPrefix(name + " == ") }))
        #expect(history.components(separatedBy: "[source |-> ").count == 3)

        let run = try runExternalGeneratedConsumer(authored + #"""

        @main struct ObserveNestedAlternatives {
            static func main() throws {
                let machines = try GeneratedNestedAlternativeOverflowModel.Machine.initialMachines()
                guard let machine = machines.first(where: { $0.state.increment == 1 }),
                      let disabled = machines.first(where: { $0.state.increment == 2 })
                else { fatalError("Missing initial states") }
                let suppressed = try MachineValidator.run(initialMachines: [disabled], maximumStates: 1,
                    checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
                guard suppressed.edges == 0, suppressed.completion == .exhausted,
                      (suppressed.orderedActionFailureHistory ?? []).isEmpty
                else { fatalError("False guard evaluated a suffix") }
                let reason = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
                var reasons: [NativeMachineEvaluationError] = []
                let outcome = try MachineValidator.run(initialMachines: [machine], maximumStates: 1,
                    checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { event in
                    if case .evaluationFailure(_, .choose, let failure) = event { reasons.append(failure) }
                }
                guard outcome.edges == 0, outcome.completion == .evaluationFailure(reason),
                      reasons == [reason, reason],
                      let rows = outcome.orderedActionFailureHistory, rows.count == 2
                else { fatalError("Expected two reached failures and no successor") }
                let first = rows[0].failure, second = rows[1].failure
                guard case .arm(let firstArm) = first.location, case .arm(let secondArm) = second.location,
                      firstArm != secondArm, first.site != second.site,
                      first.target == 1, second.target == 1,
                      first.before.map(\.target) == [2, 0], second.before.map(\.target) == [0, 2],
                      first.before.map(\.value) == [.bool(true), .int(7)],
                      second.before.map(\.value) == [.int(9), .bool(false)],
                      Set((first.before + second.before).map(\.binding) + [first.site, second.site]).count == 6,
                      first.reason == reason, second.reason == reason
                else { fatalError("Nested failures lost their scoped typed prefixes") }
                var attempted = machine
                do {
                    try attempted.send(.choose)
                    fatalError("A failed action returned a successor")
                } catch let failure as NativeMachineEvaluationError {
                    guard failure == reason, attempted.state == machine.state
                    else { fatalError("Public send lost the first error or changed the state") }
                }
                for (arm, event) in [(firstArm, first), (secondArm, second)] {
                    print([arm, event.site] + event.before.map(\.binding))
                }
            }
        }
        """#, packageInternal: true)
        try #require(run.status == 0, Comment(rawValue: run.output))
        let identities = run.output.split(separator: "\n").map { line in
            line.split { !$0.isNumber }.compactMap { Int($0) }
        }
        try #require(identities.count == 2 && identities.allSatisfy { $0.count == 4 })
        for row in identities {
            #expect(history.contains("branch |-> \(row[0]), site |-> \(row[1]),"))
        }
        let increment = try #require(program.layout.variables.first { $0.declaration.name == "increment" }).formalName
        let check = #"""
        NestedFailureRows(history) ==
               /\ Len(history) = 2
               /\ __SwiftTLAOverflowFailure0
               /\ ~__SwiftTLAOverflowFailure0_1
               /\ history[1].branch = \#(identities[0][0])
               /\ history[2].branch = \#(identities[1][0])
               /\ history[1].site = \#(identities[0][1])
               /\ history[2].site = \#(identities[1][1])
               /\ \A i \in 1..2 :
                      /\ history[i].action = 0 /\ history[i].target = 1
                      /\ history[i].payload = <<"integerOverflow", "addition", <<9223372036854775807, 1>>>>
               /\ history[1].before = <<[binding |-> \#(identities[0][2]), target |-> 2, value |-> TRUE],
                                         [binding |-> \#(identities[0][3]), target |-> 0, value |-> 7]>>
               /\ history[2].before = <<[binding |-> \#(identities[1][2]), target |-> 0, value |-> 9],
                                         [binding |-> \#(identities[1][3]), target |-> 2, value |-> FALSE]>>

        NestedFailureRegression ==
            LET history == \#(name)
            IN /\ ~ENABLED Next
               /\ IF \#(increment) = 2
                   THEN /\ history = <<>>
                        /\ ~__SwiftTLAOverflowFailure0
                        /\ ~__SwiftTLAOverflowFailure0_1
                   ELSE NestedFailureRows(history)

        """#
        let end = try #require(module.range(of: "\n====", options: .backwards))
        var configuredModule = module
        configuredModule.insert(contentsOf: "\n" + check + "\n", at: end.lowerBound)
        let cfg = "INIT Init\nNEXT Next\nINVARIANT NestedFailureRegression\nCHECK_DEADLOCK FALSE\n"
        Attachment.record(Array(configuredModule.utf8), named: "\(model).tla")
        Attachment.record(Array(cfg.utf8), named: "\(model).cfg")
    }

    private func recordConditionalProof(modelName: String, authored: String, native: String, tla: String,
                                        configuration: String, modules: [(name: String, bytes: Data)]) {
        Attachment.record(Array(authored.utf8), named: "\(modelName).swift")
        Attachment.record(Array(native.utf8), named: "\(modelName)NativeMembers.swift")
        Attachment.record(Array(tla.utf8), named: "\(modelName).tla")
        Attachment.record(Array(configuration.utf8), named: "\(modelName).cfg")
        for module in modules {
            Attachment.record(Array(module.bytes), named: "\(module.name).tla")
        }
    }

    @Test("Conditional overflow records the first failing addition and its preceding writes")
    func conditionalOverflowKeepsTheSelectedArmHistory() throws {
        let owner = packageRoot().appendingPathComponent(
            "Sources/UpstreamParity/ValidationModels/GeneratedScalarConditionalProofModel.swift")
        let original = try String(contentsOf: owner, encoding: .utf8)
        let modelName = "GeneratedScalarConditionalOverflowProofModel"
        let originalName = "GeneratedScalarConditionalProofModel"
        try #require(original.components(separatedBy: originalName).count == 3)
        var authored = original.replacingOccurrences(of: originalName, with: modelName)
        let stepCase = "case choose"
        try #require(original.components(separatedBy: stepCase).count == 2)
        let renamedLabelControl = original.replacingOccurrences(of: stepCase, with: #"case choose = "rawValue""#)
        let selectedField = "var selected: Bool = false"
        try #require(authored.components(separatedBy: selectedField).count == 2)
        authored = authored.replacingOccurrences(of: selectedField, with: """
            \(selectedField)
            package var increment: Int
            """).replacingOccurrences(of: "left: .oneOf(SetExpr<Int>.literal(2, 4)))",
                with: "left: .oneOf(SetExpr<Int>.literal(2, 4)), increment: .oneOf(SetExpr<Int>.literal(0, 1)))")
        for (flag, prefix, local, target, expression) in [
            ("true", ["Assign(state.left, to: 13)"], "left", "right", "state.left + state.increment"),
            ("false", ["Assign(state.right, to: 9223372036854775807)", "Assign(state.left, to: state.increment + 17)"],
             "right", "left", "(state.right + state.increment) + 2"),
        ] {
            let finalWrite = "Assign(state.selected, to: \(flag))"
            try #require(authored.components(separatedBy: finalWrite).count == 2)
            let arithmetic = ["Assign(state.\(local), to: 9223372036854775807)", "Assign(state.\(target), to: \(expression))"]
            let writes = flag == "true" ? prefix + [finalWrite] + arithmetic : prefix + arithmetic + [finalWrite]
            authored = authored.replacingOccurrences(of: finalWrite, with: writes.joined(separator: "\n                    "))
        }
        let declaration = try #require(Parser.parse(source: authored).statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == modelName })
        let compilation = try TLASpecVerifier.parseAndVerify(declaration)
        let tla = try SwiftNativeCompiler.artifacts(for: compilation).tla.renderedModuleSource
        let history = tla.split(separator: "\n").filter { $0.hasPrefix("__SwiftTLAActionFailureHistory0 == ") }
        #expect(history.count == 1)

        let client = try runExternalGeneratedConsumer(authored + "\n" + renamedLabelControl + #"""

        @main struct ObserveConditionalOverflow {
            static func main() throws {
                let models = try GeneratedScalarConditionalOverflowProofModel.Machine.initialMachines()
                let ordered = models.sorted {
                    ($0.state.left, $0.state.increment) < ($1.state.left, $1.state.increment)
                }
                for var machine in ordered {
                    let before = machine.state
                    if machine.state.left < machine.state.right && machine.state.increment == 0 {
                        try machine.send(.choose)
                        let expected = GeneratedScalarConditionalOverflowProofModel.State(
                            left: Int.max, right: Int.max, selected: true, increment: 0)
                        let label = try machine.formalCall(for: .choose)
                        print("success \(label.name == "choose" && label.arguments.isEmpty && machine.state == expected)")
                        continue
                    }
                    let outcome = try MachineValidator.run(initialMachines: [machine], maximumStates: 1,
                        checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
                    let amount = machine.state.increment == 0 ? 2 : 1
                    let expected = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, amount])
                    do {
                        try machine.send(.choose)
                        print("unexpected successor")
                    } catch let failure as NativeMachineEvaluationError {
                        print("send overflow \(failure == expected && machine.state == before)")
                    }
                    print("entry \(machine.state.left) increment \(machine.state.increment) edges \(outcome.edges) overflow \(outcome.completion == .evaluationFailure(expected))")
                    for event in outcome.orderedActionFailureHistory ?? [] {
                        let f = event.failure
                        guard case .arm(let branch) = f.location else { fatalError("Expected a reached arm") }
                        let before = f.before.map { binding in
                            switch binding.value {
                            case .int(let value): return "\(binding.target)=\(value)"
                            case .bool(let value): return "\(binding.target)=\(value)"
                            default: fatalError("Unexpected preceding write")
                            }
                        }.joined(separator: ",")
                        let bindings = f.before.map(\.binding)
                        let orderedBindings = f.site >= bindings.count && bindings.elementsEqual((f.site - bindings.count)..<f.site)
                        print("branch \(branch) target \(f.target) before \(before) ordered \(orderedBindings) reason \(f.reason == expected)")
                    }
                }

                let renamed = try GeneratedScalarConditionalProofModel.Machine.initialMachines()
                if var machine = renamed.first(where: { $0.state.left < $0.state.right }) {
                    try machine.send(.choose)
                    let label = try machine.formalCall(for: .choose)
                    let expected = GeneratedScalarConditionalProofModel.State(left: 2, right: 3, selected: true)
                    print("renamed label \(label.name == "rawValue" && label.arguments.isEmpty && machine.state == expected)")
                } else {
                    print("renamed label false")
                }
            }
        }
        """#, packageInternal: true)
        try #require(client.status == 0, Comment(rawValue: client.output))
        #expect(client.output.split(separator: "\n").map(String.init) == [
            "success true",
            "send overflow true",
            "entry 2 increment 1 edges 0 overflow true",
            "branch 0 target 1 before 0=13,2=true,0=\(Int.max) ordered true reason true",
            "send overflow true",
            "entry 4 increment 0 edges 0 overflow true",
            "branch 1 target 0 before 1=\(Int.max),0=17,1=\(Int.max) ordered true reason true",
            "send overflow true",
            "entry 4 increment 1 edges 0 overflow true",
            "branch 1 target 0 before 1=\(Int.max),0=18,1=\(Int.max) ordered true reason true",
            "renamed label true",
        ])
    }

    @Test("The proof input contains the generated Swift state and copy paths")
    func emittedSwiftTransitionMatchesProofInput() throws {
        let model = try compiledProofModel()
        let machine = try #require(try SwiftNativeCompiler.members(for: model).compactMap {
            $0.as(StructDeclSyntax.self)
        }.first { $0.name.text == "Machine" })
        let members = machine.memberBlock.members.map(\.decl)
        let names = ["State", "Snapshot", "__swifttlaFormalProjectionTokens",
            "formalProjection", "formalCall", "_formalCall"]
        for name in names { _ = try #require(member(named: name, in: members)) }

        let initials = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
        })
        let values = try #require(try checkedInitialValues(initials.description))
        #expect(values.first == 0 && values.second == 1)
        _ = try #require(members.first { declaration in
            guard let function = declaration.as(FunctionDeclSyntax.self) else { return false }
            return function.name.text == "_visitSuccessors"
                && function.signature.parameterClause.parameters.contains {
                    $0.firstName.text == "onEvaluationFailure"
                }
        })
    }

    @Test("A generated write is absent, compatible, or conflicting without changing a rejected value")
    func updateMergeRule() {
        var current: Int? = nil
        #expect(_NativeMachineOperations.mergeUpdate(&current, nil))
        #expect(current == nil)
        #expect(_NativeMachineOperations.mergeUpdate(&current, 3))
        #expect(current == 3)
        #expect(_NativeMachineOperations.mergeUpdate(&current, 3))
        #expect(current == 3)
        #expect(_NativeMachineOperations.mergeUpdate(&current, nil))
        #expect(current == 3)
        #expect(!_NativeMachineOperations.mergeUpdate(&current, 4))
        #expect(current == 3)
    }

    @Test("A captured Boolean equality uses its compiled operands and operator")
    func capturedBooleanEqualityKeepsCompiledComparison() throws {
        let compiled = try syntaxSpecification(GeneratedBooleanEqualityProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let action = try #require(program.behavior.actions.first)
        guard case .define(_, let comparison, _) = action.body,
              case .equal = comparison.operation, comparison.children.count == 2,
              case .stateVariable(let lhs) = comparison.children[0].operation,
              case .stateVariable(let rhs) = comparison.children[1].operation else {
            Issue.record("The Boolean source comparison was not lowered to two state reads")
            return
        }
        let variables = program.layout.variables
        #expect(lhs == variables.first(where: { $0.declaration.name == "mirror" })?.id)
        #expect(rhs == variables.first(where: { $0.declaration.name == "flag" })?.id)
        let rendered = try compiledFixture(GeneratedBooleanEqualityProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").render().tlaBundle.root.tla
        let declaration = try #require(rendered.split(separator: "\n").first {
            $0.hasPrefix("compare == ")
        })
        #expect(String(declaration) == "compare == (LET __atomic_0 == (mirror = flag) IN (LET __atomic_1 == __atomic_0 IN ((TRUE /\\ flag' = __atomic_1) /\\ UNCHANGED mirror)))")
        #expect(rendered.contains("Init ==\n  /\\ flag = FALSE\n  /\\ mirror = FALSE"))

        let machine = try GeneratedBooleanEqualityProofModel.Machine.makeMachine()
        #expect(machine.state.flag == false && machine.state.mirror == false)
        #expect(try machine.formalCall(for: .compare).name == "compare")
        let successor = try #require(machine.successors(for: .compare).first)
        #expect(successor.state.flag && successor.state.mirror == false)
    }

    @Test("A fallible captured equality keeps its checked operand and operator")
    func capturedEqualityKeepsCheckedAddition() throws {
        _ = try compiledFixture(GeneratedCheckedEqualityProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").render().tlaBundle.root.tla

        let machines = try GeneratedCheckedEqualityProofModel.Machine.initialMachines()
        #expect(machines.count == 2)
        let passing = try #require(machines.first { $0.state.left == 2 })
        let successor = try #require(passing.successors(for: .compare).first)
        #expect(successor.state.left == 2 && successor.state.right == 3)
        #expect(successor.state.matched)
        var overflowing = try #require(machines.first { $0.state.left == Int.max })
        let before = overflowing.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try overflowing.send(.compare)
        }
        #expect(overflowing.snapshot == before)
    }

    @Test("A captured scalar predicate keeps its compiled comparison and negation")
    func capturedPredicateKeepsCompiledOperators() throws {
        let compiled = try syntaxSpecification(GeneratedPredicateCaptureProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let action = try #require(program.behavior.actions.first)
        guard case .define(_, let predicate, _) = action.body,
              case .not = predicate.operation, predicate.children.count == 1,
              case .lessThan = predicate.children[0].operation,
              predicate.children[0].children.count == 2,
              case .stateVariable(let lhs) = predicate.children[0].children[0].operation,
              case .stateVariable(let rhs) = predicate.children[0].children[1].operation else {
            Issue.record("The source predicate did not lower to negated integer comparison")
            return
        }
        #expect(lhs == program.layout.variables.first(where: { $0.declaration.name == "left" })?.id)
        #expect(rhs == program.layout.variables.first(where: { $0.declaration.name == "right" })?.id)
        _ = try compiledFixture(GeneratedPredicateCaptureProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").render().tlaBundle.root.tla

        var machine = try GeneratedPredicateCaptureProofModel.Machine.makeMachine()
        #expect(machine.state.left == 2 && machine.state.right == 3)
        try machine.send(.compare)
        #expect(machine.state.matched == false)
    }

    @Test("A generated scalar guard evaluates its compiled predicate")
    func scalarGuardKeepsCompiledPredicate() throws {
        _ = try compiledFixture(GeneratedScalarGuardProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").render().tlaBundle.root.tla

        let machines = try GeneratedScalarGuardProofModel.Machine.initialMachines()
        #expect(machines.count == 2)
        var enabled = try #require(machines.first { $0.state.left == 2 })
        let disabled = try #require(machines.first { $0.state.left == 4 })
        #expect(enabled.state.right == 3 && !enabled.state.advanced)
        try enabled.send(.advance)
        #expect(enabled.state.advanced)
        #expect(try disabled.successors(for: .advance).isEmpty)
    }

    @Test("A String guard preserves its equality and complete labeled step")
    func stringGuardPreservesEqualityAndLabeledStep() throws {
        _ = try compiledFixture(GeneratedStringGuardProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").render().tlaBundle.root.tla

        let machines = try GeneratedStringGuardProofModel.Machine.initialMachines()
        #expect(machines.count == 2)
        let machine = try #require(machines.first { $0.state.left == "alpha" })
        let disabled = try #require(machines.first { $0.state.left == "beta" })
        #expect(machine.state.left == "alpha")
        #expect(machine.state.right == "alpha")
        #expect(!machine.state.advanced)
        let successors = try machine.successors(for: .advance)
        #expect(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(successor.state.left == "alpha")
        #expect(successor.state.right == "alpha")
        #expect(successor.state.advanced)
        #expect(disabled.state.right == "alpha")
        #expect(!disabled.state.advanced)
        #expect(try disabled.successors(for: .advance).isEmpty)
    }

    @Test("A generated scalar conditional selects its compiled predicate")
    func scalarConditionalKeepsCompiledPredicate() throws {
        _ = try compiledFixture(GeneratedScalarConditionalProofModel.self, in: "../../Sources/UpstreamParity/ValidationModels/GeneratedScalarConditionalProofModel.swift").render().tlaBundle.root.tla

        let owner = packageRoot().appendingPathComponent(
            "Sources/UpstreamParity/ValidationModels/GeneratedScalarConditionalProofModel.swift")
        let model = try CompiledModel(contentsOf: owner, declarationNamed: "GeneratedScalarConditionalProofModel")
        let native = try model.nativeMembers().map { $0.formatted().description }.joined(separator: "\n")
        // Both arms stage `selected`; the step body writes it once, after the condition.
        #expect(native.contains(try Regex(#"_value_selected_\d+ = _next\b"#)))

        let machines = try GeneratedScalarConditionalProofModel.Machine.initialMachines()
        #expect(machines.count == 2)
        #expect(Set(machines.map(\.state.left)) == Set([2, 4]))
        #expect(machines.allSatisfy { $0.state.right == 3 && !$0.state.selected })
        for machine in machines {
            var selected = machine
            try selected.send(.choose)
            #expect(selected.state.selected == (machine.state.left < machine.state.right))
        }
    }

    @Test("Do lowering captures the ordered copy as complete compiled updates")
    func compiledCopyKeepsOrderedReadsAndTargets() throws {
        for (modelName, firstName, secondName) in [
            ("GeneratedAtomicCopyProofModel", "first", "second"),
            ("RenamedAtomicCopyProofModel", "left", "right"),
        ] {
            let program = try compiledProofModel(named: modelName).program
            let variables = program.layout.variables
            let first = try #require(variables.first { $0.declaration.name == firstName })
            let second = try #require(variables.first { $0.declaration.name == secondName })
            let action = try #require(program.behavior.actions.first)
            guard variables.count == 2, program.behavior.actions.count == 1, action.bindings.isEmpty,
                  case .define(let firstCapture, let firstRead, let firstTail) = action.body,
                  case .stateVariable(let source) = firstRead.operation,
                  case .define(let secondCapture, let secondRead, let writes) = firstTail,
                  case .boundValue(let copiedFirst) = secondRead.operation,
                  case .and(let firstPart, let secondWrite) = writes,
                  case .and(let guardPart, let firstWrite) = firstPart,
                  case .guard_(let guardValue) = guardPart,
                  case .value(.boolean(true)) = guardValue.operation,
                  case .assign(let firstTarget, let firstValue) = firstWrite,
                  case .boundValue(let firstValueBinding) = firstValue.operation,
                  case .assign(let secondTarget, let secondValue) = secondWrite,
                  case .boundValue(let secondValueBinding) = secondValue.operation else {
                Issue.record("The compiled action no longer has the proved ordered-copy structure")
                return
            }
            #expect(source == second.id)
            #expect(copiedFirst == firstCapture)
            #expect(firstTarget == first.id && firstValueBinding == firstCapture)
            #expect(secondTarget == second.id && secondValueBinding == secondCapture)
            let onlyLeafExpressions = [firstRead, secondRead, guardValue, firstValue, secondValue]
                .allSatisfy { $0.children.isEmpty }
            #expect(onlyLeafExpressions)
        }
    }

    @Test("The checked TLA module is the model's actual generated output")
    func renderedModuleMatchesProofInput() throws {
        let rendered = try compiledFixture(GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").render().tlaBundle.root.tla

        #expect(rendered.contains("VARIABLES first, second\n"))
        let copyDefinition = "copy == (LET __atomic_0 == second IN (LET __atomic_1 == __atomic_0 IN ((TRUE /\\ first' = __atomic_0) /\\ second' = __atomic_1)))"
        #expect(rendered.contains(copyDefinition))

        let machine = try GeneratedAtomicCopyProofModel.Machine.makeMachine()
        #expect(try machine.formalCall(for: .copy).name == "copy")
        let successors = try machine.successors(for: .copy)
        #expect(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(machine.state.first == 0 && machine.state.second == 1)
        #expect(successor.state.first == 1 && successor.state.second == 1)
        let dispatched = try machine.successors()
        #expect(dispatched.count == 1)
        #expect(dispatched.first?.action == .copy)
        #expect(dispatched.first?.machine.state.first == 1)
        #expect(dispatched.first?.machine.state.second == 1)
    }

    private func checkedInitialValues(_ source: String) throws -> (first: Int, second: Int)? {
        let integerType = NSRegularExpression.escapedPattern(for: nativeIntType)
        let pattern = #"""
        \A private \s+ static \s+ func \s+ _initialStates
        \( _selectedInitial: \s* State\? \s* = \s* nil \)
        \s* throws \s* -> \s* SwiftTLA\.InitialEvaluationOutcomes \s* < \s* Snapshot \s* > \s* \{
        \s* var \s+ result: \s* \[Snapshot\] \s* = \s* \[\]
        \s* var \s+ failures: \s* \[SwiftTLA\.InitialEvaluationFailure\] \s* = \s* \[\]
        \s* var \s+ evaluatingInitializerOrdinal: \s* \#(integerType)\?
        \s* var \s+ evaluatingInitialBindings: \s* @Sendable \s* \(\) \s* throws \s* -> \s* SwiftTLA\.TLAStateProjection
        \s* = \s* \{ \s* try \s+ SwiftTLA\._nativeFormalProjection \( \s* \[\] \) \s* \}
        \s* try \s+ SwiftTLA\._visitNativeInitialBranch \s* \( \s* \{
        \s* evaluatingInitialBindings \s* = \s* \{ \s* try \s+ SwiftTLA\._nativeFormalProjection \( \s* \[\] \) \s* \}
        \s* evaluatingInitializerOrdinal \s* = \s* 0
        \s* let \s+ _value_first_0: \s* \#(integerType) \s* = \s* (-?[0-9]+)
        \s* evaluatingInitializerOrdinal \s* = \s* nil
        \s* guard \s+ SwiftTLA\._nativeIntInitialMatches \( _selectedInitial\?\.first, \s* _value_first_0 \) \s* else \s* \{ \s* return \s* \}
        \s* evaluatingInitialBindings \s* = \s* \{ \s* \[_value_first_0\] \s+ in
        \s* try \s+ SwiftTLA\._nativeFormalProjection \( \s* \[
        SwiftTLA\._nativeFormalProjectionEntry\(Self\.__swifttlaFormalProjectionTokens,\s*at:\s*0,
        \s* value: \s* SwiftTLA\._nativeFormalInt\(_value_first_0\) \) \] \) \s* \}
        \s* evaluatingInitializerOrdinal \s* = \s* 1
        \s* let \s+ _value_second_1: \s* \#(integerType) \s* = \s* (-?[0-9]+)
        \s* evaluatingInitializerOrdinal \s* = \s* nil
        \s* guard \s+ SwiftTLA\._nativeIntInitialMatches \( _selectedInitial\?\.second, \s* _value_second_1 \) \s* else \s* \{ \s* return \s* \}
        \s* SwiftTLA\._appendNativeOutcome \( &result, \s* Snapshot \( state: \s* State \( first: \s* _value_first_0, \s* second: \s* _value_second_1 \) \) \)
        \s* \}, \s* onEvaluationFailure: \s* \{ \s* failure \s+ in
        \s* SwiftTLA\._appendNativeOutcome \( &failures, \s* SwiftTLA\._nativeInitialFailure \(
        \s* evaluatingInitializerOrdinal,
        \s* failure: \s* failure, \s* projectingBefore: \s* evaluatingInitialBindings \) \)
        \s* \} \s* \)
        \s* return \s+ SwiftTLA\._nativeInitialOutcomes \s* \( \s* states: \s* result, \s* failures: \s* failures \)
        \s* \} \s* \z
        """#
        let regex = try NSRegularExpression(pattern: pattern, options: .allowCommentsAndWhitespace)
        let text = source as NSString
        guard let match = regex.firstMatch(in: source, range: NSRange(location: 0, length: text.length)),
              match.range == NSRange(location: 0, length: text.length),
              let first = Int(text.substring(with: match.range(at: 1))),
              let second = Int(text.substring(with: match.range(at: 2))) else { return nil }
        return (first, second)
    }

    private func compiledProofModel(named name: String = "GeneratedAtomicCopyProofModel") throws -> MacroCompilation {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("GeneratedAtomicUpdateProofFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == name })
        return try TLASpecVerifier.parseAndVerify(declaration)
    }

    private func member(named name: String, parameterCount: Int? = nil, in declarations: [DeclSyntax]) -> DeclSyntax? {
        declarations.first { item in
            if let function = item.as(FunctionDeclSyntax.self) {
                return function.name.text == name && (parameterCount == nil
                    || function.signature.parameterClause.parameters.count == parameterCount)
            }
            return parameterCount == nil && (item.as(StructDeclSyntax.self)?.name.text == name
                || item.as(TypeAliasDeclSyntax.self)?.name.text == name
                || item.as(VariableDeclSyntax.self)?.bindings.first?
                    .pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name)
        }
    }
}
