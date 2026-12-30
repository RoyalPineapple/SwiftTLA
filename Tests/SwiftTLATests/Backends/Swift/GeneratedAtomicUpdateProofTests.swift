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
@testable import SwiftTLACompiler

@Suite("Generated atomic update proof input")
struct GeneratedAtomicUpdateProofTests {
    @Test("A shared conditional write exports its overflow history and commits its false arm")
    func sharedConditionalWriteSelectsOrStops() throws {
        let owner = packageRoot().appendingPathComponent(
            "Sources/UpstreamParity/ValidationModels/GeneratedScalarConditionalProofModel.swift")
        let original = try String(contentsOf: owner, encoding: .utf8)
        let originalName = "GeneratedScalarConditionalProofModel"
        let modelName = "GeneratedScalarConditionalSharedPrefixProofModel"
        let prefix = "if left < right {"
        let field = "var selected = false"
        let trueWrite = "selected = true"
        let falseWrite = "selected = false"
        for marker in [originalName, prefix, field, "            " + trueWrite, "            " + falseWrite] {
            try #require(original.components(separatedBy: marker).count == 2)
        }
        let variant = original
            .replacingOccurrences(of: originalName, with: modelName)
            .replacingOccurrences(of: field, with: """
                \(field)
                    private(set) package var increment: Int = #anyOf(Set([-2, 0, 9223372036854775807]))
                """)
            .replacingOccurrences(of: "            " + trueWrite, with: """
                            right = 9223372036854775807 + right
                            \(trueWrite)
                """)
            .replacingOccurrences(of: "            " + falseWrite, with: """
                            right = 4
                            left = right
                            \(falseWrite)
                """)
            .replacingOccurrences(of: prefix, with: """
                selected = true
                        right = 3
                        left = left + increment
                        \(prefix)
                """)
        let declaration = try #require(Parser.parse(source: variant).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == modelName })
        let compilation = try ModelSourceCompiler.parseForExpansion(declaration).model
        let turn = try CheckedTurn(source: variant, declaration: modelName, identity: compilation.program.identity)
        let name = try turn.sites("choose") + " == "
        let histories = turn.bundle.tla.split(separator: "\n").filter { $0.hasPrefix(name) }
        try #require(histories.count == 1)
        let history = String(try #require(histories.first))
        #expect(history.components(separatedBy: "branch |-> <<>>").count == 2)
        #expect(history.components(separatedBy: "branch |-> <<0>>").count == 2)
        #expect(!history.contains("branch |-> <<1>>"))
        #expect(history.contains("site |-> 2, target |-> 0"))
        #expect(history.contains("site |-> 3, target |-> 1"))

        let client = try runExternalGeneratedConsumer(variant + #"""

        @main struct ObserveSharedConditionalWrite {
            static func main() throws {
                let models = try \#(modelName)._checkerSubject.initialMachines()
                guard let machine = models.first(where: { $0.left == 4 && $0.increment == 0 })
                else { fatalError("Missing authored initial state") }
                var attempted = machine
                try attempted.send(.choose)
                guard attempted.left == 4, attempted.right == 4, !attempted.selected
                else { fatalError("The false arm did not commit its updates") }
            }
        }
        """#, packageInternal: true)
        try #require(client.status == 0, Comment(rawValue: client.output))
    }

    // The action overflows in its first arm, which now traps in the author's method, so only the export is checked.
    @Test("Conditional overflow exports the program's own module and emits its machine")
    func conditionalOverflowKeepsBooleanPrefix() throws {
        let file = "GeneratedAtomicUpdateProofFixtures.swift"
        let program = try compiledFixture(GeneratedMixedPrefixOverflowModel.self, in: file).program
        let turn = try CheckedTurn(machine: GeneratedMixedPrefixOverflowModel.self, in: file)
        let source = try String(contentsOf: testSourceFile(file), encoding: .utf8)
        let explicit = try CheckedTurn(source: source, declaration: "GeneratedMixedPrefixOverflowModel", file: file, identity: program.identity)
        #expect(turn.bundle.tla == explicit.bundle.tla)
        let before = try turn.before("choose")
        let prefix = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("\(before) == ") })
        let names = try #require(prefix.firstMatch(of: #/LET (\w+) == .* IN LET (\w+) == TRUE IN /#))
        #expect(names.1 != names.2)
        #expect(prefix == "\(before) == LET \(names.1) == \(ConfiguredInt64.literal(7)) IN LET \(names.2) == TRUE IN <<\(names.1), \(names.2)>>")
        #expect(turn.bundle.tla.contains("integerOverflow.addition"))

        _ = try compiledFixture(GeneratedMixedPrefixOverflowModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").nativeMembers()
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

    @Test("Conditional overflow exports one failure history; the arm without overflow commits")
    func conditionalOverflowKeepsTheSelectedArmHistory() throws {
        let owner = packageRoot().appendingPathComponent(
            "Sources/UpstreamParity/ValidationModels/GeneratedScalarConditionalProofModel.swift")
        let original = try String(contentsOf: owner, encoding: .utf8)
        let modelName = "GeneratedScalarConditionalOverflowProofModel"
        let originalName = "GeneratedScalarConditionalProofModel"
        try #require(original.components(separatedBy: originalName).count == 2)
        var authored = original.replacingOccurrences(of: originalName, with: modelName)
        let actionLabel = "@Action mutating func choose()"
        try #require(original.components(separatedBy: actionLabel).count == 2)
        let renamedLabelControl = original.replacingOccurrences(of: actionLabel, with: #"@TLAName("rawValue") @Action mutating func choose()"#)
        let selectedField = "var selected = false"
        try #require(authored.components(separatedBy: selectedField).count == 2)
        authored = authored.replacingOccurrences(of: selectedField, with: """
            \(selectedField)
                private(set) package var increment: Int = #anyOf(Set([0, 1]))
            """)
        for (flag, prefix, local, target, expression) in [
            ("true", ["left = 13"], "left", "right", "left + increment"),
            ("false", ["right = 9223372036854775807", "left = increment + 17"], "right", "left", "(right + increment) + 2"),
        ] {
            let finalWrite = "selected = \(flag)"
            let marker = "            " + finalWrite
            try #require(authored.components(separatedBy: marker).count == 2)
            let arithmetic = ["\(local) = 9223372036854775807", "\(target) = \(expression)"]
            let writes = flag == "true" ? prefix + [finalWrite] + arithmetic : prefix + arithmetic + [finalWrite]
            authored = authored.replacingOccurrences(of: marker, with: "            " + writes.joined(separator: "\n            "))
        }
        let declaration = try #require(Parser.parse(source: authored).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == modelName })
        let compilation = try ModelSourceCompiler.parseForExpansion(declaration).model
        let turn = try CheckedTurn(source: authored, declaration: modelName, identity: compilation.program.identity)
        let name = try turn.sites("choose") + " == "
        let history = turn.bundle.tla.split(separator: "\n").filter { $0.hasPrefix(name) }
        try #require(history.count == 1)
        let selected = try #require(history.first)
        #expect(selected.contains("branch |-> <<0>>"))
        #expect(selected.contains("branch |-> <<1>>"))

        let client = try runExternalGeneratedConsumer(authored + "\n" + renamedLabelControl + #"""

        @main struct ObserveConditionalOverflow {
            static func main() throws {
                let models = try GeneratedScalarConditionalOverflowProofModel.initialMachines()
                for var machine in models where machine.left < machine.right && machine.increment == 0 {
                    try machine.send(.choose)
                    let expected = GeneratedScalarConditionalOverflowProofModel(
                        left: Int.max, right: Int.max, selected: true, increment: 0)
                    let label = try machine.formalCall(for: .choose)
                    print("success \(label.name == "choose" && label.arguments.isEmpty && machine == expected)")
                }

                let renamed = try GeneratedScalarConditionalProofModel.initialMachines()
                if var machine = renamed.first(where: { $0.left < $0.right }) {
                    try machine.send(.choose)
                    let label = try machine.formalCall(for: .choose)
                    let expected = GeneratedScalarConditionalProofModel(left: 2, right: 3, selected: true)
                    print("renamed label \(label.name == "rawValue" && label.arguments.isEmpty && machine == expected)")
                } else {
                    print("renamed label false")
                }
            }
        }
        """#, packageInternal: true)
        try #require(client.status == 0, Comment(rawValue: client.output))
        #expect(client.output.split(separator: "\n").map(String.init) == [
            "success true",
            "renamed label true",
        ])
    }

    @Test("The proof input contains the generated Swift state and copy paths")
    func emittedSwiftTransitionMatchesProofInput() throws {
        let model = try compiledProofModel()
        let members = try SwiftBackend.members(for: model)
        let names = ["fieldIdentities", "snapshot", "__swifttlaFormalProjectionTokens",
            "formalProjection", "formalCall", "_formalCall"]
        for name in names { _ = try #require(member(named: name, in: members)) }

        let initials = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
        })
        let source = initials.trimmedDescription.filter { !$0.isWhitespace }
        #expect(source.components(separatedBy: "GeneratedAtomicCopyProofModel()").count == 2)
        #expect(source.contains("Self._sameFields(_selectedInitial,_model)"))
        let start = try GeneratedAtomicCopyProofModel(configuredWith: .init())
        #expect(start.first == 0 && start.second == 1)
        let visitors = members.compactMap { $0.as(FunctionDeclSyntax.self) }.filter { $0.name.text == "visitOutcomes" }
        try #require(visitors.count == 1)
        let visitor = try #require(visitors.first)
        let parameters = visitor.signature.parameterClause.parameters
        #expect(parameters.map(\.firstName.text) == ["for", "resuming", "_"])
        let cursor = try #require(parameters.first { $0.firstName.text == "resuming" })
        #expect(cursor.type.trimmedDescription == "SwiftTLA._AuthoredCursor?")
        let local = try #require(cursor.secondName?.text)
        let body = try #require(visitor.body)
        #expect(body.trimmedDescription.contains("resuming: \(local)"))
        #expect(parameters.last?.type.trimmedDescription.contains("MachineOutcome<Self>") == true)
    }

    @Test("A captured Boolean equality uses its compiled operands and operator")
    func capturedBooleanEqualityKeepsCompiledComparison() throws {
        let program = try compiledFixture(GeneratedBooleanEqualityProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").program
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
        let rendered = try CheckedTurn(machine: GeneratedBooleanEqualityProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").bundle.tla
        let declaration = try #require(rendered.split(separator: "\n").first {
            $0.hasPrefix("compare == ")
        })
        #expect(String(declaration) == #"compare == LET matches == mirror = flag IN flag' = matches /\ UNCHANGED mirror"#)
        #expect(rendered.contains("Init ==\n    /\\ flag = FALSE\n    /\\ mirror = FALSE"))

        let machine = try GeneratedBooleanEqualityProofModel(configuredWith: .init())
        #expect(machine.flag == false && machine.mirror == false)
        #expect(try machine.formalCall(for: .compare).name == "compare")
        let successor = try #require(machine.successors(for: .compare).first)
        #expect(successor.flag && successor.mirror == false)
    }

    @Test("A fallible captured equality keeps its checked operand and operator")
    func capturedEqualityKeepsCheckedAddition() throws {
        let checkedTLA = try CheckedTurn(machine: GeneratedCheckedEqualityProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").bundle.tla
        #expect(checkedTLA.contains(#"__SwiftIntCanAdd(left,"#))

        let machines = try GeneratedCheckedEqualityProofModel.initialMachines()
        #expect(machines.count == 2)
        let passing = try #require(machines.first { $0.left == 2 })
        let successor = try #require(passing.successors(for: .compare).first)
        #expect(successor.left == 2 && successor.right == 3)
        #expect(successor.matched)
    }

    @Test("A captured scalar predicate keeps its compiled comparison and negation")
    func capturedPredicateKeepsCompiledOperators() throws {
        let program = try compiledFixture(GeneratedPredicateCaptureProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").program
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
        let checkedTLA = try CheckedTurn(machine: GeneratedPredicateCaptureProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").bundle.tla
        #expect(checkedTLA.contains(#"LET result == ~left < right IN"#))

        var machine = try GeneratedPredicateCaptureProofModel(configuredWith: .init())
        #expect(machine.left == 2 && machine.right == 3)
        try machine.send(.compare)
        #expect(machine.matched == false)
    }

    @Test("A generated scalar guard evaluates its compiled predicate")
    func scalarGuardKeepsCompiledPredicate() throws {
        let checkedTLA = try CheckedTurn(machine: GeneratedScalarGuardProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").bundle.tla
        #expect(checkedTLA.contains(#"/\ left < right"#))

        let machines = try GeneratedScalarGuardProofModel.initialMachines()
        #expect(machines.count == 2)
        var enabled = try #require(machines.first { $0.left == 2 })
        let disabled = try #require(machines.first { $0.left == 4 })
        #expect(enabled.right == 3 && !enabled.advanced)
        try enabled.send(.advance)
        #expect(enabled.advanced)
        #expect(try disabled.successors(for: .advance).isEmpty)
    }

    @Test("A String guard preserves its equality and complete labeled step")
    func stringGuardPreservesEqualityAndLabeledStep() throws {
        let checkedTLA = try CheckedTurn(machine: GeneratedStringGuardProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").bundle.tla
        #expect(checkedTLA.contains(#"left = right /\ left = "alpha" /\ left /= "beta""#))

        let machines = try GeneratedStringGuardProofModel.initialMachines()
        #expect(machines.count == 2)
        let machine = try #require(machines.first { $0.left == "alpha" })
        let disabled = try #require(machines.first { $0.left == "beta" })
        #expect(machine.left == "alpha")
        #expect(machine.right == "alpha")
        #expect(!machine.advanced)
        let successors = try machine.successors(for: .advance)
        #expect(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(successor.left == "alpha")
        #expect(successor.right == "alpha")
        #expect(successor.advanced)
        #expect(disabled.right == "alpha")
        #expect(!disabled.advanced)
        #expect(try disabled.successors(for: .advance).isEmpty)
    }

    @Test("A generated scalar conditional selects its compiled predicate")
    func scalarConditionalKeepsCompiledPredicate() throws {
        let checkedTLA = try CheckedTurn(machine: GeneratedScalarConditionalProofModel.self, in: "../../Sources/UpstreamParity/ValidationModels/GeneratedScalarConditionalProofModel.swift").bundle.tla
        #expect(checkedTLA.contains(#"IF left < right THEN selected' = TRUE /\ UNCHANGED <<left, right>> ELSE selected' = FALSE"#))

        let owner = packageRoot().appendingPathComponent(
            "Sources/UpstreamParity/ValidationModels/GeneratedScalarConditionalProofModel.swift")
        let model = try CompiledModel(contentsOf: owner, declarationNamed: "GeneratedScalarConditionalProofModel")
        let native = try model.nativeMembers().map { $0.formatted().description }.joined(separator: "\n")
        // The machine takes the step through the author's own method, not a generated step body.
        #expect(native.contains("_authoredStep("))

        let machines = try GeneratedScalarConditionalProofModel.initialMachines()
        #expect(machines.count == 2)
        #expect(Set(machines.map(\.left)) == Set([2, 4]))
        #expect(machines.allSatisfy { $0.right == 3 && !$0.selected })
        for machine in machines {
            var selected = machine
            try selected.send(.choose)
            #expect(selected.selected == (machine.left < machine.right))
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
                  case .define(.write(let firstCapture, let firstDestination, _), let firstRead, let firstTail) = action.body,
                  case .stateVariable(let source) = firstRead.operation,
                  case .define(.write(let secondCapture, let secondDestination, _), let secondRead, let writes) = firstTail,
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
            #expect(firstDestination == first.id && firstTarget == first.id && firstValueBinding == firstCapture)
            #expect(secondDestination == second.id && secondTarget == second.id && secondValueBinding == secondCapture)
            let onlyLeafExpressions = [firstRead, secondRead, guardValue, firstValue, secondValue]
                .allSatisfy { $0.children.isEmpty }
            #expect(onlyLeafExpressions)
        }
    }

    @Test("The checked TLA module is the model's actual generated output")
    func renderedModuleMatchesProofInput() throws {
        let rendered = try CheckedTurn(machine: GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").bundle.tla

        #expect(rendered.contains("VARIABLES first, second\n"))
        let bindings = try #require(rendered.firstMatch(of: #/copy == LET (__write[0-9]*) == second IN LET (__write[0-9]*) ==/#))
        #expect(bindings.1 != bindings.2)
        let copyDefinition = #"copy == LET \#(bindings.1) == second IN LET \#(bindings.2) == \#(bindings.1) IN first' = \#(bindings.1) /\ second' = \#(bindings.2)"#
        #expect(rendered.contains(copyDefinition))

        let machine = try GeneratedAtomicCopyProofModel(configuredWith: .init())
        #expect(try machine.formalCall(for: .copy).name == "copy")
        let successors = try machine.successors(for: .copy)
        #expect(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(machine.first == 0 && machine.second == 1)
        #expect(successor.first == 1 && successor.second == 1)
        let dispatched = try machine.successors()
        #expect(dispatched.count == 1)
        #expect(dispatched.first?.action == .copy)
        #expect(dispatched.first?.machine.first == 1)
        #expect(dispatched.first?.machine.second == 1)
    }

    private func compiledProofModel(named name: String = "GeneratedAtomicCopyProofModel") throws -> MacroCompilation {
        let fixture = testSourceFile("GeneratedAtomicUpdateProofFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == name })
        return try ModelSourceCompiler.parseForExpansion(declaration).model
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
