import Foundation
import UpstreamParity
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

@Suite("Ordered assignment lowering")
struct OrderedAssignmentLoweringTests {
    @Test("A dependent initializer preserves the scheduled write in a separate action")
    func otherIntInitializerRetainsActionCheck() throws {
        let model = try CompiledModel(fixtureSource: """
            @TLAModel(named: "OtherIntInitializer")
            struct OtherIntInitializer {
                var first: Int
                var second: Int

                init() {
                    first = 1
                    second = first * 2
                }

                @Process("algorithm") static func run() async throws {
                    try await step()
                }

                @Step mutating func step() { first = second }
            }
            """, declarationNamed: "OtherIntInitializer")
        let program = model.program
        let action = try #require(program.behavior.actions.first)
        let first = try #require(program.layout.variables.first { $0.declaration.name == "first" })
        let second = try #require(program.layout.variables.first { $0.declaration.name == "second" })
        guard case .and(.guard_, .define(.write(_, let target, _), let value, _)) = action.body else {
            Issue.record("The sequential action lost its evaluated write")
            return
        }
        #expect(target == first.id && value.operation == .stateVariable(second.id))
        let rendered = try model.render()
        #expect(!rendered.tlaBundle.cfg.contains("CHECK_DEADLOCK FALSE"))
    }

    /// Every model build used to run this witness inside the compiler. It now runs in tests, on the engine and
    /// example models as well as the fixtures below.
    @Test("The engine and example models' Int initializers and ordered steps agree with an independent reading",
          arguments: [
            ("Sources/SwiftTLAEngineModels/EffectDelivery.swift", "EffectDelivery"),
            ("Sources/SwiftTLAEngineModels/ExplorationControl.swift", "ExplorationControl"),
            ("Sources/SwiftTLAEngineModels/SimulationControl.swift", "SimulationControl"),
            ("Examples/ApplePlatformExamples/Sources/SortAlgorithms/SortModels.swift", "BubbleSort"),
            ("Examples/ApplePlatformExamples/Sources/SortAlgorithms/SortModels.swift", "InsertionSort"),
            ("Examples/ApplePlatformExamples/Sources/SortAlgorithms/SortModels.swift", "SelectionSort"),
            ("Examples/ApplePlatformExamples/Sources/SortAlgorithms/SortModels.swift", "MergeSort"),
            ("Examples/ApplePlatformExamples/Sources/MergeAlgorithm/SortedMerge.swift", "SortedMerge"),
          ])
    func productModelsAgreeWithWitness(_ path: String, _ name: String) throws {
        let root = packageRoot()
        let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        try OrderedIntSourceWitness.verify(source: source, declarationNamed: name)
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
                try require(cursor < row.count)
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
            var items: [Int]
            var copied: [Int]
            var marker: [Int] = [7, 9]
            var limit: Int
            var cursor = 1
            var result = 0

            init(input: [Int], otherInput: [Int]) {
                self.input = input
                self.otherInput = otherInput
                items = input
                copied = otherInput
                limit = input.count
            }

            @Process("Order") static func run() async throws {
                while try await readNext() { try await exchange() }
                try await finish()
            }

            @TLAName("Read") @Step mutating func readNext() -> Progress<Bool> {
                if limit > 1 {
                    cursor = limit - 1
                    limit -= 1
                    return .completed(true)
                } else {
                    return .completed(false)
                }
            }

            @TLAName("Exchange") @Step mutating func exchange() {
                let left = items[cursor - 1]
                let right = items[cursor]
                items.swapAt(cursor - 1, cursor)
                copied[cursor - 1] = left
                result = right * 2
            }

            @Step func finish() {}
        }
        """
        let parsed = try CompiledModel(source: authored, declarationNamed: "ProcessOrderControl").parsedSpecification
        try OrderedIntSourceWitness.verify(source: authored, declarationNamed: "ProcessOrderControl")
        let mutations = [
            ("self.input = input", "self.input = otherInput", "variables.authoredInputs"),
            ("items = input", "items = otherInput", "variables.authoredArrayInitializers"),
            ("[7, 9]", "[9, 7]", "variables.authoredArrayInitializers"),
            ("limit = input.count", "limit = otherInput.count", "variables.authoredIntInitializers"),
            ("@Process(\"Order\") ", "", "algorithms.authoredProcess"),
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
                try OrderedIntSourceWitness.verifyStruct(syntax, parsed: parsed)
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

    private func renderedResult(_ declaration: String, roots: [String]) throws -> [String: Symbol] {
        let pattern = try NSRegularExpression(pattern: #"\s+|==|/\\|[()]|=|[A-Za-z_][A-Za-z0-9_]*'?|-?[0-9]+"#)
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
        var position = 0
        func take(_ expected: String) throws {
            guard tokens.indices.contains(position), tokens[position] == expected else { throw InvalidShape.rendered }
            position += 1
        }
        func atom(_ bindings: [String: Symbol]) throws -> Symbol {
            guard tokens.indices.contains(position) else { throw InvalidShape.rendered }
            let token = tokens[position]
            position += 1
            if let number = Int(token) { return .literal(.int(number)) }
            if token == "TRUE" { return .literal(.bool(true)) }
            if token == "FALSE" { return .literal(.bool(false)) }
            if let bound = bindings[token] { return bound }
            guard let value = original[token] else { throw InvalidShape.rendered }
            return value
        }
        func action(_ bindings: [String: Symbol]) throws -> [String: Symbol] {
            if tokens.indices.contains(position), tokens[position] == "(" {
                try take("(")
                if tokens.indices.contains(position), tokens[position] == "LET" {
                    try take("LET")
                    guard tokens.indices.contains(position) else { throw InvalidShape.rendered }
                    let name = tokens[position]
                    position += 1
                    guard name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil,
                          original[name] == nil, bindings[name] == nil else { throw InvalidShape.rendered }
                    try take("==")
                    let value = try atom(bindings)
                    try take("IN")
                    var nested = bindings
                    nested[name] = value
                    let writes = try action(nested)
                    try take(")")
                    return writes
                }
                let left = try action(bindings)
                try take("/\\")
                let right = try action(bindings)
                try take(")")
                return try left.merging(right) { _, _ in throw InvalidShape.rendered }
            }
            guard tokens.indices.contains(position) else { throw InvalidShape.rendered }
            if tokens[position] == "TRUE" {
                position += 1
                return [:]
            }
            if tokens[position] == "UNCHANGED" {
                position += 1
                guard tokens.indices.contains(position), let previous = original[tokens[position]] else {
                    throw InvalidShape.rendered
                }
                let root = tokens[position]
                position += 1
                return [root: previous]
            }
            let target = tokens[position]
            position += 1
            guard target.hasSuffix("'"), original[String(target.dropLast())] != nil else {
                throw InvalidShape.rendered
            }
            try take("=")
            return [String(target.dropLast()): try atom(bindings)]
        }
        let writes = try action([:])
        guard position == tokens.count, writes.count == original.count else { throw InvalidShape.rendered }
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
            var emitter = SwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "OrderedAssignmentPrefix")))
            _ = try emitter.machineMembers()

            let module = try program.renderModule().renderedModuleSource
            let header = "advance == "
            let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
            let declaration = try #require(declarations.count == 1 ? declarations[0].dropFirst(header.count) : nil)
            #expect(try renderedResult(String(declaration), roots: roots) == expected)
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
        let module = try program.renderModule().renderedModuleSource
        let header = "advance == "
        let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
        let declaration = try #require(declarations.count == 1 ? declarations[0].dropFirst(header.count) : nil)
        #expect(try renderedResult(String(declaration), roots: roots)
            == sourceResult(statements, roots: roots))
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

    @Test("A control-free #spec loop preserves ordered source writes through both emitters")
    func authoredLoopPreservesOrderedWrites() throws {
        let specification = try syntaxSource(OrderedAlgorithmCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let sourceStep = try #require(specification.sourceAlgorithms.first?.model.sequentialSteps.first)
        let roots = ["first", "second"]
        let expected = try sourceResult(sourceStep.statements, roots: roots)
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let action = try #require(program.behavior.actions.first)
        #expect(try compiledResult(action.body, program: program) == expected)

        let module = try program.renderModule().renderedModuleSource
        let header = "copy == "
        let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
        let declaration = try #require(declarations.count == 1 ? declarations[0].dropFirst(header.count) : nil)
        #expect(try renderedResult(String(declaration), roots: roots) == expected)
        var emitter = SwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "OrderedAlgorithmCopyProofModel")))
        _ = try emitter.machineMembers()

        let machine = try OrderedAlgorithmCopyProofModel.Machine.makeMachine()
        #expect(machine.state.first == 1 && machine.state.second == 2)
        let successors = try machine.successors(for: .copy)
        #expect(successors.count == 1)
        #expect(successors.first?.state.first == 2)
        #expect(successors.first?.state.second == 2)
    }

    @Test("A sequential Do step preserves its complete control location in both outputs")
    func sequentialStepPreservesControlLocation() throws {
        let specification = try syntaxSource(SequentialCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let module = try program.renderModule()
        let copy = try #require(module.renderedActions.first { $0.sourceName == "copy" })
        let rendered = try #require(module.renderedModuleSource.split(separator: "\n").first {
            $0.hasPrefix("\(copy.renderedName) == ")
        })
        #expect(rendered.contains(#"pc' = "finish""#))

        let machine = try SequentialCopyProofModel.Machine.makeMachine()
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: pc) == .string("copy"))
        let successors = try machine.successors(for: .copy)
        let successor = try #require(successors.count == 1 ? successors.first : nil)
        #expect(successor.state.first == 2 && successor.state.second == 2)
        #expect(try successor.formalProjection(of: successor.snapshot).value(for: pc)
            == .string("finish"))
    }

    @Test("Successful ordered Int action supplies authored and physical assignment proof")
    func successfulIntActionSuppliesAssignmentProof() throws {

        let initial = try SequentialDependentIntInitialProofModel.Machine.makeMachine()
        let successors = try initial.successors()
        try #require(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(successor.machine.state.first == 5)
        #expect(successor.machine.state.second == 4)
    }

    @Test("Generated ordered Int validation retains initial failures and selected checks")
    func orderedIntValidationKeepsInitialOutcomes() throws {
        // The checks are selected on the rendered output, so the model needs no in-model validation.
        let model = try CompiledModel(fixtureSource: """
            @TLAModel(named: "OrderedIntValidationOutput")
            struct OrderedIntValidationOutput {
                var value = 0

                @Process("algorithm") static func run() async throws {
                    try await step()
                }

                @Step mutating func step() { value += 1 }

                @Invariant var selected: Bool { true }
                @Invariant var omitted: Bool { false }
            }
            """, declarationNamed: "OrderedIntValidationOutput")
        let rendered = try model.render()
        let cfg = rendered.tlaBundle.cfg
        #expect(cfg.contains("INVARIANT selected\n"))
        #expect(cfg.contains("INVARIANT __SwiftTLAEvaluationOK\n"))

        let selectedOutput = try rendered.selectingChecks(
            ModelChecks<String>(properties: ["selected"], checkDeadlock: false),
            formalPropertyNames: ["selected": "selected"])
        #expect(selectedOutput.invariantNames == ["selected"])
        #expect(selectedOutput.intrinsicInvariantNames == ["__SwiftTLAEvaluationOK"])
        #expect(!selectedOutput.checksDeadlock)
        let emptyOutput = try rendered.selectingChecks(
            ModelChecks<String>(properties: [], checkDeadlock: false), formalPropertyNames: [:])
        #expect(emptyOutput.invariantNames.isEmpty)
        #expect(emptyOutput.intrinsicInvariantNames == ["__SwiftTLAEvaluationOK"])
        #expect(!emptyOutput.checksDeadlock)
        let selectedCFG = selectedOutput.tlaBundle.cfg
        #expect(selectedCFG.contains("INVARIANT selected\n"))
        #expect(selectedCFG.contains("CHECK_DEADLOCK FALSE\n"))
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
                _ = try variedProgram.renderModule()
            } catch {
                Issue.record("Valid expanded Int members \(members) failed their output check: \(error)")
            }
        }
    }

    @Test("The emitted TLA assignment action has the source's complete symbolic result")
    func renderedCopyKeepsOrderedReadsAndTargets() throws {
        let roots = ["first", "second"]
        let step = try #require(try syntaxSource(GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").sourceAtomicSteps.first)
        let expected = try sourceResult(step.model.statements, roots: roots)
        let module = try compiledFixture(GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").render().tlaBundle.root.tla
        let name = step.model.label.name
        let header = "\(name) == "
        let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
        let declaration = try #require(declarations.count == 1 ? declarations[0].dropFirst(header.count) : nil)
        #expect(module.contains("\nNext == \(name)\n"))
        #expect(try renderedResult(String(declaration), roots: roots) == expected)
        #expect(throws: InvalidShape.self) { try renderedResult("TRUE", roots: roots) }
    }

    private func orderedSource(_ body: String, fields: [String] = ["first", "second"],
                               actionCases: String = "case copy, finish") throws
      -> (closure: ClosureExprSyntax, state: StructDeclSyntax, header: SpecTypeHeader, enums: [SourceEnum], parsed: TLASpec) {
        let source = """
        enum OrderedInt {
            struct State {
                \(fields.map { "var \($0): Int" }.joined(separator: "\n"))
            }
            enum Action: String, CaseIterable, Sendable { \(actionCases) }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) \(body)
            }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
        let members = declaration.memberBlock.members
        let spec = try #require(try ModelSpecificationSyntax.find(in: members, defaultName: "OrderedInt"))
        let header = try #require(spec.header)
        let metadata = try SourceDeclarationTypes.metadata(in: members, actionNamespace: header.actions)
        let state = try #require(metadata.structs["State"])
        return (spec.closure, state, header, metadata.enums, try parsedAuthoredStateSpec(declaration))
    }

    private func initializerSource(_ first: String, _ second: String, third: String? = nil) -> String {
        """
        { (scope: SpecificationScope) in
            let state = State.initially(in: scope, first: \(first), second: \(second)\(third.map { ", third: " + $0 } ?? ""))
            let algorithm = Algorithm {
                Do(Action.copy) {
                    Assign(state.first, to: state.second + 1)
                    Assign(state.second, to: state.first)
                }
            }
            algorithm
        }
        """
    }

    private func verifyInitializerSource(_ body: String, fields: [String] = ["first", "second"],
                                         against altered: String? = nil) throws -> IRProgram {
        let input = try orderedSource(body, fields: fields)
        let parsed = try altered.map { try orderedSource($0, fields: fields).parsed } ?? input.parsed
        try #require(parsed.diagnostics.isEmpty)
        try OrderedIntSourceWitness.verify(input.closure, parsed: parsed, enums: input.enums,
                                               authoredState: input.state, header: input.header)
        return try IRProgram(inputs: SourceTypeResolver().resolve(in: parsed.compile()))
    }

    @Test("Authored Int literals preserve their values across radices")
    func authoredRadixInitializers() throws {
        for value in [-2_000_000_000, -2_000_000_001, 1_000_000_000_000_000_000, 1_000_000_000_000_000_001,
                      1_000_000_000_999_999_999, 1_000_000_001_000_000_000,
                      -1_000_000_000_000_000_000, -1_000_000_000_000_000_001] {
            let program = try verifyInitializerSource(initializerSource(".value(1)", ".value(State.initial(\\.first) + \(value))"))
            _ = try program.renderModule()
            var emitter = SwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "OrderedInt")))
            _ = try emitter.machineMembers()
        }
        for spelling in ["0x1", "0b1", "0o1", "1_000", "-0x8000000000000000"] {
            let second = #".value(State.initial(\.first) + 2)"#
            let source = initializerSource(".value(\(spelling))", second)
            _ = try verifyInitializerSource(source)
            #expect(throws: CompilationDiagnostic.self) {
                try verifyInitializerSource(source, against: initializerSource(".value(3)", second))
            }
        }
    }

    @Test("Root Int initializer sources verify, render and reject changed initializers")
    func rootIntInitializerObservations() throws {
        let fields = ["first", "second", "third"]
        let cases = [
            "7", "3 + 4", "+(-(-(3 + 4)))",
            "Int.max", "Int.max + -1", "+Int.max",
            "Expr(7)", "Expr(3 + 4)", "Expr(Int.max + -1)",
            "Expr(1) + (Expr(2) + 4)", "Expr(Int.max) + 1",
            "Expr(Int.max) + 1 + (Expr(Int.min) + -1)",
        ]
        for first in cases {
            let second = #".value(State.initial(\.first))"#
            let third = #".value(State.initial(\.second) + 1)"#
            let source = initializerSource(".value(\(first))", second, third: third)
            let program = try verifyInitializerSource(source, fields: fields)
            _ = try program.renderModule()
            var emitter = SwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "OrderedInt")))
            _ = try emitter.machineMembers()
            for mutant in [
                initializerSource(".value(8)", second, third: third),
                initializerSource(".value(\(first))", #".value(State.initial(\.first) + 1)"#, third: third),
                initializerSource(".value(\(first))", second, third: #".value(1 + State.initial(\.second))"#),
            ] {
                #expect(throws: CompilationDiagnostic.self) { try verifyInitializerSource(source, fields: fields, against: mutant) }
            }
        }
    }
}
