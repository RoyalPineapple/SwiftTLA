import Foundation
import UpstreamParity
import SwiftTLAExport
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLADeclarationExpansion
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

@Suite("Ordered assignment lowering")
struct OrderedAssignmentLoweringTests {
    @Test("A dependent initializer preserves the scheduled write in a separate action")
    func otherIntInitializerRetainsActionCheck() throws {
        let source = """
            @TLAModel
            struct OtherIntInitializer {
                private(set) var first: Int
                private(set) var second: Int

                init() {
                    first = 1
                    second = first * 2
                }

                @TLAName("algorithm") @Process private static func run() async throws {
                    try await step()
                }

                @Step private mutating func step() { first = second }
            }
            """
        let checked = try checkedModel(source: source, declaration: "OtherIntInitializer")
        let first = try #require(checked.fields.firstIndex { $0.name.swift == "first" })
        let second = try #require(checked.fields.firstIndex { $0.name.swift == "second" })
        guard case .value(let firstStart) = checked.fields[first].start,
              case .value(let secondStart) = checked.fields[second].start,
              case .apply(.intMultiply, let operands) = secondStart.kind else {
            Issue.record("Expected the two dependent initializers")
            return
        }
        #expect(firstStart.kind == .int(1))
        #expect(operands.map(\.kind) == [.field(.init(first)), .int(2)])

        try #require(checked.processes.count == 1)
        let process = try #require(checked.processes.first)
        #expect(process.positions.cases.map(\.text) == ["step", "Done"])
        guard case .value(let initialPosition) = checked.fields[process.position.index].start else {
            Issue.record("Expected an initial process position")
            return
        }
        #expect(initialPosition.kind == .enumCase(0, []))
        try #require(process.steps.count == 1)
        let actionIndex = try #require(process.steps.first)
        try #require(checked.actions.indices.contains(actionIndex))
        let action = checked.actions[actionIndex]
        #expect(action.name.swift == "step")
        try #require(action.body.count == 3)
        guard case .when(let condition, _) = action.body[0],
              case .apply(.equal, let entry) = condition.kind,
              case .assign(let target, let value, _) = action.body[1],
              case .assign(let position, let next, _) = action.body[2] else {
            Issue.record("Expected the process guard, scheduled write, and terminal position update in order")
            return
        }
        #expect(entry.map(\.kind) == [.field(process.position), .enumCase(0, [])])
        #expect(target.index == first && value.kind == .field(.init(second)))
        #expect(position == process.position && next.kind == .enumCase(1, []))
        let rendered = try checked.exported()
        #expect(rendered.configuration.contains("CHECK_DEADLOCK TRUE"))
        #expect(rendered.tla.contains("first' = second"))
    }

    /// Every model build used to run this witness inside the compiler. It now runs in tests, on the engine and
    /// example models as well as the fixtures below.
    @Test("The engine and example models' Int initializers and ordered steps agree with an independent reading",
          arguments: [
            ("Sources/EngineModels/ExplorationControl.swift", "ExplorationControl"),
            ("Sources/EngineModels/SimulationControl.swift", "SimulationControl"),
            ("Demo/Models/Sources/SortAlgorithms/SortModels.swift", "BubbleSort"),
            ("Demo/Models/Sources/SortAlgorithms/SortModels.swift", "InsertionSort"),
            ("Demo/Models/Sources/SortAlgorithms/SortModels.swift", "SelectionSort"),
            ("Demo/Models/Sources/SortAlgorithms/SortModels.swift", "MergeSort"),
            ("Demo/Models/Sources/MergeAlgorithm/SortedMerge.swift", "SortedMerge"),
          ])
    func productModelsAgreeWithWitness(_ path: String, _ name: String) throws {
        let root = packageRoot()
        let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        var shared: [String: DeclSyntax] = [:]
        if name == "ExplorationControl" {
            let peers = root.appendingPathComponent("Sources/EngineModels/EngineGraphs.swift")
            let file = Parser.parse(source: try String(contentsOf: peers, encoding: .utf8))
            let outcome = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
                .first { $0.name.text == "ExplorationOutcome" })
            shared[outcome.name.text] = sharedSyntax(of: outcome)
        }
        try OrderedIntSourceWitness.verify(source: source, declarationNamed: name, shared: shared)
    }

    @Test("The struct witness rejects changed initializers, ordered writes and one-based operands")
    func authoredStructIntSyntaxRejectsDrift() throws {
        let authored = """
        @TLAModel
        struct IndexedInt {
            var row: [Int] = [7, 7]
            var cursor = 0
            var result = 0

            @TLAName("Copy") @Action mutating func copy() throws {
                try #when(cursor < row.count)
                if cursor == 0 {
                    let saved = row[cursor]
                    let other = row[1]
                    result = saved
                    cursor += 1
                } else {
                    result = row[0]
                }
            }
        }
        """
        let parsed = try CompiledModel(source: authored, declarationNamed: "IndexedInt").parsedSpecification
        try OrderedIntSourceWitness.verify(source: authored, declarationNamed: "IndexedInt")
        let mutations = [
            ("var result = 0", "var result = 1", "variables.authoredIntInitializers"),
            ("@TLAName(\"Copy\")", "@TLAName(\"Moved\")", "actions.authoredLabels"),
            ("result = saved", "result = other", "actions.Copy.authoredSyntax"),
            ("result = row[0]", "result = row[1]", "actions.Copy.authoredSyntax"),
            ("result = saved\n            cursor += 1", "cursor += 1\n            result = saved", "actions.Copy.authoredSyntax"),
        ]
        for (before, after, path) in mutations {
            let changed = authored.replacingOccurrences(of: before, with: after)
            try #require(changed != authored)
            let syntax = try #require(Parser.parse(source: changed).statements.first?.item.as(StructDeclSyntax.self))
            do {
                try OrderedIntSourceWitness.verifyStruct(syntax, parsed: parsed)
                Issue.record("The struct witness accepted \(before) changed to \(after)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == path)
            }
        }
    }

    @Test("The process witness rejects changed initializers, await order, writes and physical array operands")
    func authoredProcessIntSyntaxRejectsDrift() throws {
        let authored = """
        @TLAModel
        struct ProcessOrderControl {
            let input: [Int]
            let otherInput: [Int]
            private(set) var items: [Int]
            private(set) var copied: [Int]
            private(set) var marker: [Int] = [7, 9]
            private(set) var limit: Int
            private(set) var cursor = 1
            private(set) var result = 0

            init(input: [Int], otherInput: [Int]) {
                self.input = input
                self.otherInput = otherInput
                items = input
                copied = otherInput
                limit = input.count
            }

            @TLAName("Order") @Process private static func run() async throws {
                while try await readNext() { try await exchange() }
                try await finish()
            }

            @TLAName("Read") @Step private mutating func readNext() -> Progress<Bool> {
                if limit > 1 {
                    cursor = limit - 1
                    limit -= 1
                    return .completed(true)
                } else {
                    return .completed(false)
                }
            }

            @TLAName("Exchange") @Step private mutating func exchange() {
                let left = items[cursor - 1]
                let right = items[cursor]
                items.swapAt(cursor - 1, cursor)
                copied[cursor - 1] = left
                result = right * 2
            }

            @Step private func finish() {}
        }
        """
        let checked = try checkedModel(source: authored, declaration: "ProcessOrderControl")
        try OrderedIntSourceWitness.verify(source: authored, declarationNamed: "ProcessOrderControl")
        let mutations = [
            ("self.input = input", "self.input = otherInput", "variables.authoredInputs"),
            ("items = input", "items = otherInput", "variables.authoredArrayInitializers"),
            ("[7, 9]", "[9, 7]", "variables.authoredArrayInitializers"),
            ("limit = input.count", "limit = otherInput.count", "variables.authoredIntInitializers"),
            ("@TLAName(\"Order\") @Process ", "", "algorithms.authoredProcess"),
            ("{ try await exchange() }", "{}", "algorithms.Order.authoredLabels"),
            ("{ try await exchange() }\n        try await finish()", "{ try await finish() }\n        try await exchange()",
             "algorithms.Order.authoredLabels"),
            ("@TLAName(\"Exchange\")", "@TLAName(\"Moved\")", "algorithms.Order.authoredLabels"),
            ("cursor = limit - 1\n            limit -= 1", "limit -= 1\n            cursor = limit - 1", "actions.Read.authoredSyntax"),
            (".completed(true)", ".pending", "actions.Read.authoredSyntax"),
            ("items.swapAt(cursor - 1, cursor)", "items.swapAt(cursor, cursor - 1)", "actions.Exchange.authoredSyntax"),
            ("copied[cursor - 1] = left", "copied[cursor] = left", "actions.Exchange.authoredSyntax"),
            ("result = right * 2", "result = left * 2", "actions.Exchange.authoredSyntax"),
        ]
        for (before, after, path) in mutations {
            let changed = authored.replacingOccurrences(of: before, with: after)
            try #require(changed != authored)
            let syntax = try #require(Parser.parse(source: changed).statements.first?.item.as(StructDeclSyntax.self))
            do {
                try OrderedIntSourceWitness.verifyProcessStruct(syntax, checked: checked)
                Issue.record("The process witness accepted \(before) changed to \(after)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == path)
            }
        }
    }

    private enum Symbol: Equatable {
        case initial(String)
        case literal(TLAValue)
    }

    private enum InvalidShape: Error {
        case source
        case lowered
        case rendered
    }

    private func value(
        _ expression: StateExpr, state: [String: Symbol], bindings: [String: Symbol] = [:]
    ) throws -> Symbol {
        switch expression {
        case .variable(let name):
            if let bound = bindings[name] { return bound }
            guard let current = state[name] else { throw InvalidShape.source }
            return current
        case .value(let literal): return .literal(literal)
        default: throw InvalidShape.source
        }
    }

    private func initial(_ roots: [String]) -> [String: Symbol] {
        Dictionary(uniqueKeysWithValues: roots.map { ($0, .initial($0)) })
    }

    private func sourceResult(
        _ statements: [AlgorithmStatementModel], roots: [String]
    ) throws -> [String: Symbol] {
        var state = initial(roots)
        for statement in statements {
            guard case .set(let target, let expression) = statement,
                  case .root(let root) = target, state[root] != nil else { throw InvalidShape.source }
            state[root] = try value(expression, state: state)
        }
        return state
    }

    private func loweredResult(_ action: ActionExpr, roots: [String]) throws -> [String: Symbol] {
        let original = initial(roots)
        var writes: [String: Symbol] = [:]
        func visit(_ action: ActionExpr, bindings: [String: Symbol]) throws {
            switch action {
            case .define(let definition, let expression, let body):
                let name = definition.name
                guard bindings[name] == nil, original[name] == nil else { throw InvalidShape.lowered }
                var nested = bindings
                nested[name] = try value(expression, state: original, bindings: bindings)
                try visit(body, bindings: nested)
            case .and(let left, let right):
                try visit(left, bindings: bindings)
                try visit(right, bindings: bindings)
            case .guard_(.value(.bool(true))): break
            case .assign(.named(let root), let expression):
                guard original[root] != nil, writes[root] == nil else { throw InvalidShape.lowered }
                writes[root] = try value(expression, state: original, bindings: bindings)
            case .unchanged(.named(let root)):
                guard let previous = original[root], writes[root] == nil else { throw InvalidShape.lowered }
                writes[root] = previous
            default: throw InvalidShape.lowered
            }
        }
        try visit(action, bindings: [:])
        guard writes.count == original.count else { throw InvalidShape.lowered }
        return writes
    }

    private func lower(_ statements: [AlgorithmStatementModel], roots: [String]) throws -> ActionExpr {
        let step = AtomicStep(model: .init(label: .init(name: "advance"), statements: statements))
        let action = try AlgorithmLowerer.lowerAtomicStep(step, avoiding: Set(roots)).action
        return ActionNormalization.complete(action, variables: roots.map { NamedVar(name: $0, initial: .int(0)) })
    }

    private func compiledResult(
        _ action: IRAction, program: IRProgram
    ) throws -> [String: Symbol] {
        let names = Dictionary(uniqueKeysWithValues: program.layout.variables.map { ($0.id, $0.declaration.name) })
        let original = initial(program.layout.variables.map(\.declaration.name))
        var writes: [String: Symbol] = [:]
        func value(_ expression: IRExpr, bindings: [BinderID: Symbol]) throws -> Symbol {
            guard expression.children.isEmpty else { throw InvalidShape.lowered }
            switch expression.operation {
            case .stateVariable(let id):
                guard let name = names[id], let current = original[name] else { throw InvalidShape.lowered }
                return current
            case .boundValue(let id):
                guard let bound = bindings[id] else { throw InvalidShape.lowered }
                return bound
            case .value(.integer(let number)): return .literal(.int(number))
            case .value(.boolean(let boolean)): return .literal(.bool(boolean))
            default: throw InvalidShape.lowered
            }
        }
        func visit(_ action: IRAction, bindings: [BinderID: Symbol]) throws {
            switch action {
            case .define(let definition, let expression, let body):
                let id = definition.binder
                guard bindings[id] == nil else { throw InvalidShape.lowered }
                var nested = bindings
                nested[id] = try value(expression, bindings: bindings)
                try visit(body, bindings: nested)
            case .and(let left, let right):
                try visit(left, bindings: bindings)
                try visit(right, bindings: bindings)
            case .guard_(let predicate):
                guard try value(predicate, bindings: bindings) == .literal(.bool(true)) else {
                    throw InvalidShape.lowered
                }
            case .assign(let id, let expression):
                guard let name = names[id], writes[name] == nil else { throw InvalidShape.lowered }
                writes[name] = try value(expression, bindings: bindings)
            case .unchanged(let id):
                guard let name = names[id], let previous = original[name], writes[name] == nil else {
                    throw InvalidShape.lowered
                }
                writes[name] = previous
            default: throw InvalidShape.lowered
            }
        }
        try visit(action, bindings: [:])
        guard writes.count == original.count else { throw InvalidShape.lowered }
        return writes
    }

    private func definition(_ name: String, in module: String) throws -> String {
        let header = name + " =="
        let definitions = module.components(separatedBy: "\n\n").filter { $0.hasPrefix(header) }
        try #require(definitions.count == 1)
        return String(definitions[0].dropFirst(header.count))
    }

    /// Interpret the checked writer's closed fragment for these tests. Every character
    /// must belong to a binding, a guard, a write or an explicit unchanged field.
    private func renderedResult(_ declaration: String, roots: [String], from position: String? = nil) throws -> [String: Symbol] {
        let pattern = try NSRegularExpression(pattern: #"\s+|==|/\\|<<|>>|,|=|[A-Za-z_][A-Za-z0-9_]*'?|-?[0-9]+|"[A-Za-z]+""#)
        let text = declaration as NSString
        var tokens: [String] = []
        var offset = 0
        while offset < text.length {
            guard let match = pattern.firstMatch(in: declaration, range: NSRange(location: offset, length: text.length - offset)),
                  match.range.location == offset else { throw InvalidShape.rendered }
            let token = text.substring(with: match.range)
            if !token.first!.isWhitespace { tokens.append(token) }
            offset = match.range.upperBound
        }
        let original = initial(roots)
        var bindings: [String: Symbol] = [:]
        var writes: [String: Symbol] = [:]
        var remaining = tokens[...]
        func next() throws -> String {
            guard let token = remaining.popFirst() else { throw InvalidShape.rendered }
            return token
        }
        func take(_ expected: String) throws {
            guard try next() == expected else { throw InvalidShape.rendered }
        }
        func atom() throws -> Symbol {
            let token = try next()
            if let number = Int(token) { return .literal(.int(number)) }
            if token == "TRUE" { return .literal(.bool(true)) }
            if token == "FALSE" { return .literal(.bool(false)) }
            if token.first == "\"" { return .literal(.string(String(token.dropFirst().dropLast()))) }
            guard let value = bindings[token] ?? original[token] else { throw InvalidShape.rendered }
            return value
        }
        func write(_ name: String, _ symbol: Symbol) throws {
            guard original[name] != nil, writes.updateValue(symbol, forKey: name) == nil else { throw InvalidShape.rendered }
        }
        if remaining.first == "/\\" { try take("/\\") }
        if let position {
            try take("position")
            try take("=")
            try take("\"\(position)\"")
            try take("/\\")
        }
        while remaining.first == "LET" {
            try take("LET")
            let name = try next()
            guard name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil,
                  original[name] == nil, bindings[name] == nil else { throw InvalidShape.rendered }
            try take("==")
            let value = try atom()
            bindings[name] = value
            try take("IN")
        }
        repeat {
            let target = try next()
            if target == "UNCHANGED" {
                let tuple = remaining.first == "<<"
                if tuple { try take("<<") }
                while true {
                    let name = try next()
                    try write(name, .initial(name))
                    guard tuple, remaining.first == "," else { break }
                    try take(",")
                }
                if tuple { try take(">>") }
            } else {
                guard target.hasSuffix("'") else { throw InvalidShape.rendered }
                try take("=")
                try write(String(target.dropLast()), atom())
            }
            if remaining.isEmpty { break }
            try take("/\\")
        } while true
        guard writes.count == original.count else { throw InvalidShape.rendered }
        return writes
    }

    @Test("Straight-line copy and literal assignments read the preceding complete state")
    func straightLineAssignmentsPreserveOrderedState() throws {
        let roots = ["x", "y", "z"]
        let statements: [AlgorithmStatementModel] = [
            .set(target: .root("x"), value: .variable("y")),
            .set(target: .root("y"), value: .variable("x")),
            .set(target: .root("x"), value: .value(.int(3))),
            .set(target: .root("z"), value: .variable("x")),
        ]
        for prefix in 0...statements.count {
            let source = Array(statements.prefix(prefix))
            let expected = try sourceResult(source, roots: roots)
            #expect(try loweredResult(lower(source, roots: roots), roots: roots) == expected)

            var specification = TLASpec(name: "OrderedAssignmentPrefix", variables: roots.map {
                NamedVar(name: $0, initial: .int(0))
            }, actions: [], invariants: [])
            specification.sourceAtomicSteps = [AtomicStep(model: .init(
                label: .init(name: "advance"), statements: source))]
            let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
            let compiled = try #require(program.behavior.actions.first)
            #expect(try compiledResult(compiled.body, program: program) == expected)

            let statements = ["x = y", "y = x", "x = 3", "z = x"].prefix(prefix)
            let model = try checkedModel(source: """
                @TLAModel struct OrderedAssignmentPrefix {
                    private(set) var x = 0
                    private(set) var y = 0
                    private(set) var z = 0
                    @Action mutating func advance() {
                        \(statements.joined(separator: "\n"))
                    }
                }
                """, declaration: "OrderedAssignmentPrefix")
            let declaration = try definition("advance", in: model.exportedForComparison().tla)
            #expect(try renderedResult(declaration, roots: roots) == expected)
        }
    }

    @Test("Boolean literals and copies keep their complete TLA+ assignment meaning")
    func booleanAssignmentsPreserveOrderedState() throws {
        let roots = ["flag", "copy"]
        let statements: [AlgorithmStatementModel] = [
            .set(target: .root("flag"), value: .value(.bool(true))),
            .set(target: .root("copy"), value: .variable("flag")),
        ]
        var specification = TLASpec(name: "OrderedBooleanAssignments", variables: roots.map {
            NamedVar(name: $0, initial: .bool(false))
        }, actions: [], invariants: [])
        specification.sourceAtomicSteps = [AtomicStep(model: .init(
            label: .init(name: "advance"), statements: statements))]
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let action = try #require(program.behavior.actions.first)
        let expected = try sourceResult(statements, roots: roots)
        #expect(try compiledResult(action.body, program: program) == expected)
        let checked = try checkedModel(source: """
            @TLAModel struct OrderedBooleanAssignments {
                private(set) var flag = false
                private(set) var copy = false
                @Action mutating func advance() { flag = true; copy = flag }
            }
            """, declaration: "OrderedBooleanAssignments")
        let declaration = try definition("advance", in: checked.exportedForComparison().tla)
        #expect(try renderedResult(declaration, roots: roots) == expected)
    }

    @Test("A standalone write keeps untouched roots and unused action parameters out of its capture names")
    func independentCapturesAvoidEntryDeclarations() throws {
        var specification = try syntaxSource(GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift")
        specification.variables.append(NamedVar(name: "__atomic_0", initial: .int(7)))
        let step = try #require(specification.sourceAtomicSteps.first)
        specification.sourceAtomicSteps[0] = AtomicStep(model: step.model,
            bindings: [ActionBinding(name: "__atomic_1", values: [.int(3)])])
        let lowered = try #require(specification.loweredSourceModel().actions.first)
        guard case .define(let first, _, .define(let second, .variable(let read), _)) = lowered.body else {
            throw InvalidShape.lowered
        }
        let captures: Set = [first.name, second.name]
        #expect(captures.count == 2 && captures.isDisjoint(with: ["__atomic_0", "__atomic_1"]))
        #expect(read == first.name)
        _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
    }

    @Test("A control-free process loop preserves ordered source writes through both emitters")
    func authoredLoopPreservesOrderedWrites() throws {
        let compiled = try compiledFixture(OrderedAlgorithmCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let roots = ["first", "second"]
        // Both writes in the authored copy turn read the entry value of second.
        let expected: [String: Symbol] = ["first": .initial("second"), "second": .initial("second")]
        let file = testSourceFile("OrderedStepFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let checked = try checkedModel(source: source, declaration: "OrderedAlgorithmCopyProofModel", file: file.path)
        let first = try #require(checked.fields.firstIndex { $0.name.swift == "first" })
        let second = try #require(checked.fields.firstIndex { $0.name.swift == "second" })
        let process = try #require(checked.processes.first)
        let step = try #require(process.steps.first)
        let action = checked.actions[step]
        #expect(action.name.swift == "copy")
        try #require(action.body.count == 4)
        guard case .when(let condition, _) = action.body[0],
              case .apply(.equal, let positionCheck) = condition.kind,
              case .assign(let firstWrite, let firstValue, _) = action.body[1],
              case .assign(let secondWrite, let secondValue, _) = action.body[2],
              case .assign(let position, let repeatPosition, _) = action.body[3] else {
            Issue.record("Expected the two ordered writes between process position checks")
            return
        }
        #expect(positionCheck.map(\.kind) == [.field(process.position), .enumCase(0, [])])
        #expect(firstWrite.index == first && firstValue.kind == .field(.init(second)))
        #expect(secondWrite.index == second && secondValue.kind == .field(.init(first)))
        #expect(position == process.position && repeatPosition.kind == .enumCase(0, []))

        let turn = try CheckedTurn(machine: OrderedAlgorithmCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let declaration = try definition(turn.action("copy"), in: turn.bundle.tla)
        let written = try renderedResult(declaration, roots: roots + ["position"], from: "copy")
        #expect(written == expected.merging(["position": .literal(.string("copy"))]) { _, new in new })
        // The machine the macro generates from the authored struct calls its `copy` step.
        _ = try compiled.nativeMembers()

        let machine = try OrderedAlgorithmCopyProofModel(configuredWith: .init())
        #expect(machine.first == 1 && machine.second == 2)
        let successors = try machine.successors(for: .copy)
        #expect(successors.count == 1)
        #expect(successors.first?.first == 2)
        #expect(successors.first?.second == 2)
    }

    @Test("A sequential process step preserves its complete control location in both outputs")
    func sequentialStepPreservesControlLocation() throws {
        let turn = try CheckedTurn(machine: SequentialCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let copy = try definition(turn.action("copy"), in: turn.bundle.tla)
        let written = try renderedResult(copy, roots: ["first", "second", "position"], from: "copy")
        #expect(written == ["first": .initial("second"), "second": .initial("second"), "position": .literal(.string("finish"))])

        let machine = try SequentialCopyProofModel(configuredWith: .init())
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: pc) == .string("copy"))
        let successors = try machine.successors(for: .copy)
        let successor = try #require(successors.count == 1 ? successors.first : nil)
        #expect(successor.first == 2 && successor.second == 2)
        #expect(try successor.formalProjection(of: successor.snapshot).value(for: pc)
            == .string("finish"))
    }

    @Test("Successful ordered Int action supplies authored and physical assignment proof")
    func successfulIntActionSuppliesAssignmentProof() throws {

        let initial = try SequentialDependentIntInitialProofModel(configuredWith: .init())
        let successors = try initial.successors()
        try #require(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(successor.machine.first == 5)
        #expect(successor.machine.second == 4)
    }

    @Test("Generated ordered Int validation retains initial failures and selected checks")
    func orderedIntValidationKeepsInitialOutcomes() throws {
        // The checks are selected on the rendered output, so the model needs no in-model validation.
        // A wide zero preserves the start and makes the action's overflow check observable.
        let model = try checkedModel(source: """
            @TLAModel
            struct OrderedIntValidationOutput {
                private(set) var value = 9_223_372_036_854_775_807 - 9_223_372_036_854_775_807

                @TLAName("algorithm") @Process private static func run() async throws {
                    try await step()
                }

                @Step private mutating func step() { value += 1 }

                @Invariant var selected: Bool { true }
                @Invariant var omitted: Bool { false }
            }
            """, declaration: "OrderedIntValidationOutput")
        let rendered = try model.exportedForComparison()
        #expect(rendered.configuration.contains("INVARIANT selected\n"))
        #expect(rendered.configuration.contains("INVARIANT omitted\n"))
        #expect(rendered.tla.contains("__SwiftIntCanAdd(value,"))
        let selected = try #require(TLAName("selected"))
        for selection: Set<TLAName> in [[selected], []] {
            let config = try rendered.checks.selecting(selection, checkDeadlock: false)
            #expect(config.contains("INVARIANT selected\n") == !selection.isEmpty)
            #expect(!config.contains("INVARIANT omitted\n"))
            #expect(config.contains("INVARIANT step_defined\n"))
            #expect(config.contains("INVARIANT TypeOK\n"))
            #expect(config.contains("CHECK_DEADLOCK FALSE\n"))
        }
    }

    @Test("Bound action values retain ordered reads through source lowering")
    func boundValueFeedsLaterAssignment() throws {
        let variables = [NamedVar(name: "value", initial: .int(0)),
                         NamedVar(name: "copied", initial: .int(0))]
        let step = AtomicStep(model: .init(label: .init(name: "select"), statements: [
            .set(target: .root("value"), value: .variable("member")),
            .set(target: .root("copied"), value: .variable("value")),
        ]), bindings: [ActionBinding(name: "member", values: [.int(1), .int(2)])])
        var specification = TLASpec(name: "BoundOrderedAssignments", variables: variables,
            actions: [], invariants: [])
        specification.sourceAtomicSteps = [step]
        let inputs = try SourceTypeResolver().resolve(in: specification.compile())
        let program = try IRProgram(inputs: inputs)
        let untypedAction = try #require(inputs.semantics.behavior.actions.first)
        let compiledAction = try #require(program.behavior.actions.first)
        #expect(untypedAction.id == compiledAction.id)
        let untypedBinding = try #require(untypedAction.bindings.first)
        #expect(untypedBinding.literalMembers?.count == 2,
            "Original binding domain: \(untypedBinding.domain.diagnosticName)")
        #expect(compiledAction.bindings.first?.domain.children.count == 2)
        for members in [[2, 10], [-2, -1], [Int.min, 0], [Int.max, 0],
                        [-2_000_000_000, 0], [1_000_000_000_000_000_000, 0]] {
            var varied = specification
            varied.sourceAtomicSteps = [AtomicStep(model: step.model,
                bindings: [ActionBinding(name: "member", values: members.map(TLAValue.int))])]
            let variedProgram = try IRProgram(inputs: SourceTypeResolver().resolve(in: varied.compile()))
            try #require(variedProgram.behavior.actions.first?.bindings.first?.literalMembers?.count == 2)
            do {
                let values = members.map(String.init).joined(separator: ", ")
                let checked = try checkedModel(source: """
                    @TLAModel struct BoundOrderedAssignments {
                        private(set) var value = 0
                        private(set) var copied = 0
                        @Action mutating func select(@In(Set([\(values)])) member: Int) {
                            value = member
                            copied = value
                        }
                    }
                    """, declaration: "BoundOrderedAssignments")
                let module = try checked.exportedForComparison()
                #expect(module.tla.contains("select(member) =="))
                #expect(module.tla.contains(#"Next == \E member \in {"#))
                #expect(module.tla.contains("} : select(member)"))
                let body = try definition("select(member)", in: module.tla)
                let copies = body.matches(of: #/LET (__write\d*) == (\w+) IN/#)
                try #require(copies.count == 2)
                #expect(copies[0].2 == "member" && copies[1].2 == copies[0].1)
            } catch {
                Issue.record("Valid expanded Int members \(members) failed their output check: \(error)")
            }
        }
    }

    @Test("The emitted TLA assignment action has the source's complete symbolic result")
    func renderedCopyKeepsOrderedReadsAndTargets() throws {
        let roots = ["first", "second"]
        let expected: [String: Symbol] = ["first": .initial("second"), "second": .initial("second")]
        let turn = try CheckedTurn(machine: GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift")
        let name = try turn.action("copy")
        let declaration = try definition(name, in: turn.bundle.tla)
        #expect(turn.bundle.tla.contains("\nNext == \(name)\n"))
        #expect(try renderedResult(declaration, roots: roots) == expected)
        let wrong = declaration.replacingOccurrences(of: "second' =", with: "first' =")
        try #require(wrong != declaration)
        #expect(throws: InvalidShape.self) { try renderedResult(wrong, roots: roots) }
        #expect(throws: InvalidShape.self) { try renderedResult("TRUE", roots: roots) }
    }
}
