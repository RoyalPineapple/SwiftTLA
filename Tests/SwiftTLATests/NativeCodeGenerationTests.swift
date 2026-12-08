import SwiftTLACompilerSupport
import Foundation
import Testing
@testable import UpstreamParity
@testable import SwiftTLA
import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax
import SwiftBasicFormat
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct NativeCodeGenerationTests {

    @Test("Camera record and cancel each compile to one straight-line transition")
    func cameraTransitionBodies() throws {
        let source = packageRoot().appendingPathComponent("Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift")
        let file = Parser.parse(source: try String(contentsOf: source, encoding: .utf8))
        let declaration = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "CameraWorkflow" })
        let model = try TLASpecVerifier.parseAndVerify(declaration)
        let runtime = try #require(try SwiftNativeCompiler.members(for: model).compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let methods = runtime.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        for name in ["record", "cancelRecording"] {
            let action = try #require(model.api.actions.first { $0.swiftIdentifier == name })
            let method = try #require(methods.first { $0.name.text == "_visitUpdates\(action.compiledAction.ordinal)" })
            let body = try #require(method.body)
            let tokens = body.tokens(viewMode: .sourceAccurate).map(\.text)
            #expect(!tokens.contains { $0.hasPrefix("_actionPart") })
            #expect(tokens.filter { $0 == "_emit" }.count == 1)
        }
    }


    @Test("An external app executes the generated machine after its source is removed")
    func standaloneMachine() throws {
        let client = try runExternalGeneratedConsumer("""
        import Foundation
        import SwiftTLA
        import SwiftTLAMacros
        @TLAModel struct Counter {
            struct State { var count = 0 }
            enum Step: String, CaseIterable, Sendable { case tick }
            static var spec: TLASpec {
                #spec(State.self, actions: Step.self) { state in
                    Do(Step.tick) { state.count.set(state.count + 1) }
                }
            }
        }
        @main struct App {
            static func main() throws {
                try FileManager.default.removeItem(atPath: #filePath)
                var machine = try Counter.makeMachine()
                try machine.send(.tick)
                print(machine.state.count)
            }
        }
        """)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.trimmingCharacters(in: .whitespacesAndNewlines) == "1")
    }

    @Test("Paired compiler output retains the host's parameterless refinement entry")
    func pairedParameterlessRefinementEntry() throws {
        let state = ConfiguredWideIntegerSuccessModel.State(small: 3, maximum: 7, committed: false)
        let mapped = ConfiguredWideIntegerSuccessModel.Machine.RefinementState(small: 3, maximum: 7, committed: false)
        let machine = try ConfiguredWideIntegerSuccessModel.Machine._machineForRefinement(mapped, configuration: .init())
        #expect(machine.state == state)

        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("ConfiguredWideIntegerOutcomeFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "ConfiguredWideIntegerSuccessModel" })
        let model = try TLASpecVerifier.parseAndVerify(declaration)
        let artifacts = try SwiftNativeCompiler.artifacts(for: model)
        let machineDeclaration = try #require(artifacts.swiftMembers.compactMap { $0.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
        let entries = machineDeclaration.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter {
            $0.name.text == "_machineForRefinement" &&
                $0.signature.parameterClause.parameters.map(\.firstName.text) == ["_", "configuration"]
        }
        try #require(entries.count == 1, "The paired Swift product lost the macro's refinement entry")
        let members = try SwiftNativeCompiler.members(for: model)
        #expect(members.map(\.trimmedDescription) == artifacts.swiftMembers.map(\.trimmedDescription))
        let swift = artifacts.swiftMembers.map(\.trimmedDescription).joined(separator: "\n\n")
        Attachment.record(Array(swift.utf8), named: "PairedParameterlessMembers.swift")
        Attachment.record(Array(artifacts.tla.renderedModuleSource.utf8), named: "PairedParameterless.tla")
        let cfg = try artifacts.tla.configuration.render(usesSymmetryReduction: false)
        Attachment.record(Array(cfg.utf8), named: "PairedParameterless.cfg")
    }

    @Test("finite union ordering emits linear rank switches instead of a Cartesian case table")
    func boundsFiniteUnionOrderingSize() throws {
        let compilation = try TLASpec("FiniteOrdering") { Var("value", 0) }.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let first = CompiledValueType.finite((0..<32).map(CompiledValue.integer))
        let second = CompiledValueType.finite((32..<64).map(CompiledValue.integer))
        let declarations = NativeTypeDeclarations(types: [first, second], literals: [], namedDomains: [:])
        let emitter = NativeSwiftEmitter(
            model: try MacroCompilation(typeName: "FiniteOrdering", program: program), sharedTypes: declarations)
        let generated = try emitter.ordering(.oneOf(first, second))
        let helpers = try emitter.sharedHelperDeclarations().map(\.description).joined(separator: "\n")
        #expect(generated.hasPrefix("FiniteOrdering._nativeOrder"))
        #expect(try emitter.ordering(.oneOf(first, second)) == generated)
        #expect(try emitter.sharedHelperDeclarations().map(\.description).joined(separator: "\n") == helpers)
        #expect((helpers + generated).components(separatedBy: "case ").count - 1 <= 8 * 32)
        for (extra, expectedNative) in [
            ("", true),
            ("\nlet unexpectedFormalValue: SwiftTLA.TLAValue = .int(0)", false),
            ("\nlet unexpectedFormalValue = SwiftTLA.TLAValue.int(0)", false)
        ] {
            let candidate = generated + extra
            if !expectedNative {
                #expect(candidate != generated)
                #expect(candidate.components(separatedBy: "unexpectedFormalValue").count == 2)
            }
            let syntax = Parser.parse(source: "struct Expansion {\n\(helpers)\nstatic let order = \(candidate)\n}")
            #expect(!syntax.hasError)
            let tokens = Array(syntax.tokens(viewMode: .sourceAccurate))
            let nativeOnly = tokens.enumerated().allSatisfy { index, token in
                token.tokenKind != .identifier("TLAValue") || (
                    tokens[..<index].suffix(2).map(\.text) == ["SwiftTLA", "."]
                    && [[".", "IntegerLiteralType"], [".", "BooleanLiteralType"],
                        [".", "StringLiteralType"]].contains(tokens.dropFirst(index + 1).prefix(2).map(\.text)))
            }
            #expect(nativeOnly == expectedNative)
        }
    }

    @Test("Bound parameters retain source APIs and valid emitted declaration names")
    func preservesBindingNames() throws {
        for (sourceName, expected) in [("amount", "amount"), ("WF_amount", "_WF_amount"),
                                       ("SF_amount", "_SF_amount"), ("_1", "v_1"),
                                       ("TRUE", "TRUE_1"), ("FALSE", "FALSE_1"), ("BOOLEAN", "BOOLEAN_1"), ("STRING", "STRING_1")] {
            let compilation = try TLASpec(name: "BindingNames", variables: [
                .init(name: "count", initial: .int(0))
            ], actions: [.init(name: "advance", body: .assign(.named("count"), .variable(sourceName)),
                bindings: [.init(name: sourceName, values: [.int(1), .int(2)])])], invariants: []).compile()
            let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
            let parameter = try #require(program.behavior.actions.first?.bindings.first?.binder)
            let name = try #require(compilation.bindings.binderName(parameter))
            #expect(name == expected)
            #expect(program.binderNames[parameter] == name)
            let api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions)
            #expect(api.actions.first?.bindings.first?.swiftIdentifier == sourceName)
            #expect(api.actions.first?.bindings.first?.isPublic == true)
            let runtime = CompiledRuntime(compilation: compilation)
            let initial = try #require(try runtime.initialStates().first)
            let count = try #require(compilation.layout.testVariableID(named: "count"))
            #expect(Set(try runtime.successors(from: initial).map { try $0.state.value(for: count) })
                == [.integer(1), .integer(2)])
            var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "BindingNames", program: program))
            let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
            #expect(generated.contains("_\(name)_\(parameter.ordinal)"))
        }
    }

    @Test("Record construction and access retain keys across execution and TLA rendering", arguments: [
        ("z", true), ("IF", true), ("WF_", true), ("_", true),
        ("WF_z", false), ("SF_z", false), ("_1", false)
    ])
    func recordFieldNames(field: String, bareField: Bool) throws {
        let record = StateRecordExpression([
            .init(name: field, value: .variable("count")),
            .init(name: "a", value: .variable("__RecordIdentity_record0"))
        ])
        let domain = StateExpr.unionAll(.setMap(.setMap(.recordLiteral(.init([
            .init(name: field, value: .variable("second")),
            .init(name: "a", value: .variable("first"))
        ])), "second", .value(.set([.int(0), .int(1)]))),
            "first", .value(.set([.int(0), .int(1)]))))
        var specification = TLASpec(name: "RecordIdentity", variables: [
            .init(name: "count", initial: .int(0)),
            .init(name: "__RecordIdentity_record0", initial: .int(2)),
            .init(name: "raw", initial: .record(TLARecord([
                .init(field, .int(0)), .init("a", .constant("__tla_fn_0"))
            ])))
        ], actions: [], invariants: [
            .init(name: "Equal", body: .equal(.recordLiteral(record), .recordLiteral(record))),
            .init(name: "Read", body: .equal(.recordAccess(.recordLiteral(record), field), .int(0))),
            .init(name: "Domain", body: .equal(.cardinality(domain), .int(4)))
        ])
        if field == "z" {
            specification.invariants.append(.init(name: "Empty", body: .equal(
                .recordLiteral(StateRecordExpression(orderedFields: [])), .value(.record(TLARecord([]))))))
        }
        if field == "WF_z" {
            let failing = StateRecordExpression(orderedFields: [
                .init(name: field, value: .int(0)),
                .init(name: "a", value: .divide(.int(1), .int(0)))
            ])
            specification.invariants.append(.init(name: "StrictRead", body: .equal(
                .recordAccess(.recordLiteral(failing), field), .int(0))))
        }
        let compilation = try specification.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let predicate = try #require(program.behavior.invariants.first).predicate.expression
        let constructor = try #require(predicate.children.first)
        guard case .recordLiteral(let fields) = constructor.operation else {
            Issue.record("Expected resolved record construction")
            return
        }
        #expect(fields == ["a", field].sorted())
        #expect(constructor.children.map(\.resultType) == [.int, .int])
        var recordNameIndex = 0
        let syntax = try constructor.operation.tlaSyntax(operandCount: constructor.children.count,
            binderName: { _ in "unused" }, recordName: {
                defer { recordNameIndex += 1 }
                return "record\(recordNameIndex)"
            })
        let text = syntax.compactMap { part -> String? in
            if case .text(let value) = part { return value }
            return nil
        }.joined()
        if bareField {
            #expect(text.contains("\(field) |-> "))
        } else {
            #expect(!text.contains("\(field) |-> "))
            #expect(text.contains("\"\(field)\""))
            #expect(text.contains("\\in {"))
        }
        #expect(syntax.compactMap { part -> Int? in
            if case .operand(let index) = part { return index }
            return nil
        } == Array(fields.indices))
        var values: [CompiledValue] = fields.map { .integer($0 == "a" ? 2 : 0) }
        try constructor.operation.apply(to: &values, operandCount: 2)
        #expect(values == [.record(CompiledRecord([
            .init(key: .string("a"), value: .integer(2)),
            .init(key: .string(field), value: .integer(0))
        ]))])
        let read = try #require(program.behavior.invariants.first { $0.name == "Read" })
        let access = try #require(read.predicate.expression.children.first)
        #expect(access.operation == .recordAccess(field))
        #expect(access.resultType == .int)
        try access.operation.apply(to: &values, operandCount: 1)
        #expect(values == [.integer(0)])
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try #require(try runtime.initialStates().first)
        for invariant in compilation.semantics.behavior.invariants {
            if invariant.name == "StrictRead" {
                #expect(throws: EvalError.divisionByZero) {
                    try runtime.invariantHolds(invariant, in: initial)
                }
            } else {
                #expect(try runtime.invariantHolds(invariant, in: initial))
            }
        }
        let bundle = try compilation.render().tlaBundle
        let typed = try program.renderModule().renderedModuleSource
        for source in [bundle.tla, typed] {
            if field == "WF_z" {
                let strict = try #require(source.split(whereSeparator: \.isNewline).first { $0.hasPrefix("StrictRead ==") })
                #expect(strict.contains("CHOOSE "))
                #expect(strict.contains("\\in {<<"))
            }
            if field == "z" {
                let empty = try #require(source.split(whereSeparator: \.isNewline).first { $0.hasPrefix("Empty ==") })
                #expect(empty.components(separatedBy: "\\in {} |-> TRUE]").count - 1 == 2)
            }
            if bareField {
                #expect(source.contains(".\(field)"))
                #expect(source.contains("\(field): "))
            } else {
                #expect(!source.contains("\(field) |-> "))
                #expect(!source.contains(".\(field)"))
                #expect(!source.contains("\(field): "))
                #expect(source.contains("[\"\(field)\"]"))
                #expect(!source.contains("[__RecordIdentity_record0 \\in"))
                #expect(source.contains("<<count, __RecordIdentity_record0>>"))
                #expect(!source.contains("[__tla_fn_0 \\in"))
                #expect(source.contains(") -> __tla_fn_0"))
            }
        }
    }

    @Test("Fixed record updates omit unused storage while retaining operand evaluation")
    func fixedRecordUpdatesAvoidUnusedBindings() throws {
        let specification = TLASpec(name: "RecordUpdate", variables: [
            .init(name: "record", initial: .record(TLARecord([.init("count", .int(0))])))
        ], actions: [
            .init(name: "advance", body: .assign(.named("record"), .except(
                .variable("record"), .value(.string("count")), .int(1))))
        ], invariants: [])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let model = try MacroCompilation(typeName: "RecordUpdate", program: program)
        var emitter = NativeSwiftEmitter(model: model)
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(!generated.contains("let _updatedKey"))
        #expect(!generated.contains("let _originalValue"))
        #expect(generated.contains("_ = state.state.record"))
        #expect(generated.contains("let _replacementValue"))
        #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
    }

    @Test("Resolved checked views retain their formal constraint and failure behavior")
    func resolvedViewsPreserveConstraints() throws {
        let specification = TLASpec(name: "CheckedView", variables: [], actions: [], invariants: [
            .init(name: "Valid", body: .equal(.assertView(.int(1), .integer), .int(1)))
        ])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let predicate = try #require(program.behavior.invariants.first).predicate.expression
        let view = try #require(predicate.children.first)
        #expect(view.operation == .assertView(.integer))
        #expect(view.resultType == .int)
        var values: [CompiledValue] = [.boolean(false), .integer(1)]
        try view.operation.apply(to: &values, operandCount: 1)
        #expect(values == [.boolean(false), .integer(1)])
        var invalid: [CompiledValue] = [.string("one")]
        #expect(throws: EvalError.noMatchingCase) {
            try view.operation.apply(to: &invalid, operandCount: 1)
        }
    }

    @Test("The evaluated model uses the complete enum declaration for both compiler outputs")
    func resolvesEvaluatedNumericEnumDeclaration() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("EvaluatedNumericEnumProjectionFixture.swift")
        let name = String(describing: EvaluatedNumericEnumProjectionFixture.self)
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let authored = try AuthoredCopySyntax.select(source: source, modelName: name)
        let specification = try syntaxSource(EvaluatedNumericEnumProjectionFixture.self, in: "EvaluatedNumericEnumProjectionFixture.swift")
        let (compilation, _) = try specification.compileRetainingSequentialControl(
            retainingSequentialAssignmentTargets: true)
        let inputs = try authored.resolvedInputs(for: compilation)
        let model = try CompiledModel(source: source, declarationNamed: name)
        let program = model.program
        try #require(program.identity == compilation.identity)
        #expect(program.enums.cases["Number"]?.map(\.value) == [.integer(1), .integer(7)])
        let number = try #require(program.layout.variables.first { $0.declaration.name == "number" })
        #expect(program.variableTypes[number.id] == .named("Number"))
        let action = try #require(program.behavior.actions.first)
        let definitions = try #require(program.verifiedDefinitions[action.id])
        let first = try #require(definitions.first)
        let second = try #require(definitions.dropFirst().first)
        let targets = try #require(model.sequentialAssignmentTargets[action.id])
        try #require(targets == compilation.orderedSequentialAssignmentTargets[action.id])
        let sum = try #require(program.layout.variables.first { $0.declaration.name == "sum" })
        #expect(!program.requiresOrderedIntOutput(action.id))
        #expect(targets == [first.binder: number.id, second.binder: sum.id])

        let convertedRead = try #require(second.value.children.first)
        #expect(convertedRead.operation == .convert)
        let verifiedRead = try #require(program.integerReadComputation(convertedRead))
        guard case .boundValue(let supplyingBinder) = verifiedRead.operation else {
            Issue.record("The returned conversion did not read an earlier assignment")
            return
        }
        #expect(supplyingBinder == first.binder)
        #expect(targets[supplyingBinder] == number.id)

        let proofRows = try #require(OrderedRHSTLAProof.verifiedAssignmentDefinitionRows(definitions, program: program))
        let conversion = try #require(proofRows.dropFirst().first)
        let child = #"[operation |-> <<"binding", \#(supplyingBinder.ordinal)>>, children |-> <<>>, resultType |-> <<"named", "Number">>]"#
        #expect(conversion.contains(#"operation |-> "convert", children |-> <<\#(child)>>"#))
        #expect(conversion.contains(#"cases |-> <<<<"one", 1>>, <<"seven", 7>>>>"#))
        #expect(conversion.contains(#"formalDomain |-> {1, 7}"#))
        #expect(conversion.contains("readProjections |-> <<["))
        let compared = try #require(definitions.dropFirst().first?.readProjections.first)
        #expect(compared.original.operation == .boundValue(supplyingBinder))
        #expect(compared.child.operation == .boundValue(supplyingBinder))
        #expect(compared.wrapper.operation == .convert)
        #expect(compared.incomingType == .named("Number"))
        #expect(compared.expectedType == .int)
        Attachment.record(Array(proofRows.joined(separator: "\n").utf8), named: "\(name)VerifiedAssignmentRows.txt")

        // The earlier binding and the entry field both encode Number.one.
        // A valid value conversion must still read the right declaration.
        let entryRead = CompiledExpression(operation: .stateVariable(number.id),
            resultType: convertedRead.computationType, children: [])
        let staleRead = CompiledExpression(operation: convertedRead.operation,
            resultType: convertedRead.resultType, children: [entryRead])
        #expect(program.integerReadComputation(staleRead)?.operation == .stateVariable(number.id))
        let stale = action.map { expression in
            guard expression.hasSameOccurrence(as: second.value) else { return expression }
            return .init(operation: expression.operation, resultType: expression.resultType,
                children: [staleRead] + Array(expression.children.dropFirst()))
        }
        let original = try #require(inputs.semantics.behavior.actions.first { $0.id == action.id })
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolved(original, resolved: stale,
                variableTypes: inputs.variableTypes, resolvedVariableTypes: program.variableTypes,
                resolvedBindingTypes: program.bindingTypes, projectedProgram: program)
        }

        let tla = try program.renderModule()
        let membersSyntax = try model.nativeMembers()
        let machine = try #require(membersSyntax.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        try #require(ConfiguredInt64.isDeclared(in: tla.renderedModuleSource))
        let renderedPlusCal = try program.renderAuthoredPlusCal(declarations: tla)
        let plusCal = try #require(renderedPlusCal)
        #expect(!ConfiguredInt64.isDeclared(in: plusCal))
        #expect(!plusCal.contains("__\(name)_Int64"))
        let visitor = try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.first {
            $0.name.text == "_visitUpdates\(action.id.ordinal)"
        })
        #expect(visitor.description.contains("case .`seven`: return 7"))
        let binder = try #require(program.binderNames[first.binder])
        #expect(tla.evaluationFailureDeclarations.contains {
            $0.hasPrefix("__SwiftTLAOverflowBefore") && $0.contains(binder)
        })
        Attachment.record(Array(source.utf8), named: "\(name).swift")
        Attachment.record(Array(tla.renderedModuleSource.utf8), named: "\(name).tla")
        let cfg = try tla.configuration.render(usesSymmetryReduction: false)
        Attachment.record(Array(cfg.utf8), named: "\(name).cfg")
        let members = membersSyntax.map { $0.formatted().description }.joined(separator: "\n\n")
        let parsed = Parser.parse(source: members)
        try #require(!parsed.hasError)
        let emitted = membersSyntax.flatMap { $0.tokens(viewMode: .sourceAccurate).map(\.text) }
        let decoded = parsed.tokens(viewMode: .sourceAccurate).map(\.text).filter { !$0.isEmpty }
        try #require(emitted.elementsEqual(decoded, by: { $0.utf8.elementsEqual($1.utf8) }))
        Attachment.record(Array(members.utf8), named: "\(name)NativeMembers.swift")

        guard case .and(.guard_, let body) = action.body else {
            Issue.record("The resolved assignment action lost its control guard")
            return
        }
        let actionLayout = try #require(program.layout.actions.first { $0.id == action.id })
        let counter = try #require(program.layout.variables.first { $0.declaration.origin == .programCounter })
        let destination = try #require(program.layout.controlLocations.first { $0.sourceName == "Done" })
        let destinationValue = try CompiledValue.controlLocation(destination.id).rendered(using: program.layout)
        let actual = try #require(OrderedRHSPhysicalAction.decode(in: tla.renderedModuleSource,
            action: actionLayout.renderedName, body: body, fields: [number, sum], counter: counter,
            destination: destinationValue.description, program: program, assignmentTargets: targets,
            verified: definitions))
        let actualReads = try #require(actual.assignments.first { $0.binder == second.binder }?.rhsReads)
        #expect(actualReads.contains(.tuple([.string("binding"), .int(supplyingBinder.ordinal), .int(1)])))
        let probes = try #require(OrderedRHSPhysicalAction.overflowProbes(in: tla,
            actionOrdinal: action.id.ordinal, paths: [actual.action.captures], requiringNamedBefore: true))
        let probe = try #require(probes.sites.first { $0.row == 2 })
        let prefix = try #require(probe.before)
        #expect(probe.operands.body.contains(ConfiguredInt64.literal(.max)))
        #expect(prefix.body.contains(ConfiguredInt64.literal(1)))

        // The observer runs on the same initial world, independently of the
        // original CFG's evaluation invariant, which deliberately reports failure.
        let observerName = name + "OverflowObserver"
        let observer = """
        ---- MODULE \(observerName) ----
        EXTENDS \(name)
        CapturedOverflow ==
            /\\ \(probe.failed.name)
            /\\ \(probe.operation.name) = "addition"
            /\\ \(probe.operands.name) = <<\(ConfiguredInt64.literal(1)), \(ConfiguredInt64.literal(.max))>>
            /\\ \(prefix.name) = <<\(ConfiguredInt64.literal(1))>>
            /\\ ~ENABLED \(actionLayout.renderedName)
        ====
        """
        Attachment.record(Array(observer.utf8), named: "\(observerName).tla")
        Attachment.record(Array("INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE\nINVARIANT CapturedOverflow\n".utf8),
            named: "\(observerName).cfg")


        let authoredModel = NativeScalarAuthoredModel(source: source, name: name)
        let nativeRows = try nativeScalarActionDefinitions(members, program: program,
            comparisons: model.orderedActionComparisons, selectedActionOrdinal: action.id.ordinal, authored: authoredModel)
        let nativeProjections = try #require(nativeRows.split(whereSeparator: \.isNewline).first {
            $0.hasPrefix("NativeSelectedProjectedReads == ")
        })
        #expect(nativeProjections.contains("capture |-> 2"))
        #expect(nativeProjections.contains("node |-> 1"))
        #expect(nativeProjections.contains("operand |-> <<\"capture\", 1>>"))
        #expect(nativeProjections.contains("sourceType |-> <<\"named\", \"Number\">>"))
        #expect(nativeProjections.contains("destinationType |-> \"int\""))
        #expect(nativeProjections.contains("cases |-> <<<<\"one\", 1>>, <<\"seven\", 7>>>>"))
        let conversionPattern = #"case\s+\.`seven`:\s+return\s+7\b"#
        var search = members.startIndex..<members.endIndex
        var testedConversions = 0
        while let corrupt = members.range(of: conversionPattern, options: .regularExpression, range: search) {
            let changed = members.replacingCharacters(in: corrupt, with: "case .`seven`: return 1")
            try #require(!Parser.parse(source: changed).hasError)
            #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
                try nativeScalarActionDefinitions(changed, program: program,
                    comparisons: model.orderedActionComparisons, selectedActionOrdinal: action.id.ordinal, authored: authoredModel)
            }
            testedConversions += 1
            search = corrupt.upperBound..<members.endIndex
        }
        try #require(testedConversions > 0)

        let algorithm = try #require(specification.sourceAlgorithms.first).model
        var multiStep = specification
        let followUp = AlgorithmStepModel(label: .init(name: "followUp"), statements: [.skip], loopCondition: nil)
        multiStep.sourceAlgorithms = [.init(model: .init(name: algorithm.name, components: algorithm.components + [.step(followUp)]))]
        let (multiStepCompilation, _) = try multiStep.compileRetainingSequentialControl(
            retainingSequentialAssignmentTargets: true)
        let multiStepProgram = try CompiledProgram(inputs: authored.resolvedInputs(for: multiStepCompilation))
        let multiStepModule = try multiStepProgram.renderModule()
        #expect(ConfiguredInt64.isDeclared(in: multiStepModule.renderedModuleSource))
        #expect(multiStepProgram.layout.actions.contains { $0.declaration.name == "followUp" })

        func withStepPrefix(_ statement: AlgorithmStatementModel) -> TLASpec {
            let components = algorithm.components.map { component in
                guard case .step(let step) = component else { return component }
                return .step(.init(label: step.label, statements: [statement] + step.statements,
                    loopCondition: step.loopCondition))
            }
            var variant = specification
            variant.sourceAlgorithms = [.init(model: .init(name: algorithm.name, components: components))]
            return variant
        }
        let skipped = withStepPrefix(.skip)
        let (skippedWithRetention, _) = try skipped.compileRetainingSequentialControl(
            retainingSequentialAssignmentTargets: true)
        #expect(skippedWithRetention.identity == (try skipped.compile()).identity)
        #expect(skippedWithRetention.orderedSequentialAssignmentTargets.isEmpty)

        let rejected = withStepPrefix(.rejected(.invalidTarget))
        let rejectedModel = try #require(rejected.sourceAlgorithms.first).model
        let rejectedSchedule = rejectedModel.resolvingAtomicSteps(retainingScalarCopyRoutes: false,
            retainingSequentialAssignmentTargets: true)
        #expect(rejectedSchedule.assignmentTargets.isEmpty)
        let rejection = try #require(rejected.sourceAlgorithms.first?.validate().first)
            .compilationDiagnostic(algorithmName: algorithm.name)
        #expect(throws: rejection) { try rejected.compile() }
        #expect(throws: rejection) {
            try rejected.compileRetainingSequentialControl(retainingSequentialAssignmentTargets: true)
        }
    }

    @Test("The nominal word outcome consumes independent authored assignment rows")
    func configuredNominalWordOutcomeProof() throws {
        let name = String(describing: EvaluatedNumericEnumProjectionFixture.self)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent(name + ".swift")
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let selection = try AuthoredCopySyntax.select(source: source, modelName: name)
        let spec = try syntaxSource(EvaluatedNumericEnumProjectionFixture.self, in: "EvaluatedNumericEnumProjectionFixture.swift")
        let (compiled, sequential) = try spec.compileRetainingSequentialControl(
            retainingSequentialAssignmentTargets: true)
        let model = try CompiledModel(source: source, declarationNamed: name)
        let program = model.program
        try #require(program.identity == compiled.identity)
        let rendered = try program.renderModule()
        let action = try #require(program.behavior.actions.first)
        let targets = try #require(model.sequentialAssignmentTargets[action.id])
        try #require(targets == compiled.orderedSequentialAssignmentTargets[action.id])
        let comparison = try #require(model.orderedActionComparisons[action.id])
        let authored: AuthoredCopySyntax.ArithmeticProofInput
        do {
            authored = try AuthoredCopySyntax.arithmeticProofInput(selection, spec: spec,
                renderedModule: rendered.moduleName, sourceAction: "advance", sequential: sequential, moduleSuffix: "NominalWord")
        } catch {
            Issue.record("Independent authored arithmetic input failed: \(error)")
            return
        }
        #expect(authored.module.contains("MasterAuthoredNominalOccurrences"))
        let configured: (name: String, bytes: Data, configuration: String)?
        do {
            configured = try OrderedRHSTLAProof.configuredReadProof(
                rendered, program: program, selected: action.id, assignmentTargets: targets,
                comparison: comparison, source: authored)
        } catch {
            Issue.record("Configured read proof generation failed: \(error)")
            return
        }
        let proof = try #require(configured)
        let layout = program.layout
        let pc = try #require(layout.variables.first { $0.declaration.origin == .programCounter })
        let done = try #require(layout.controlLocations.first { $0.sourceName == "Done" })
        let destination = try CompiledValue.controlLocation(done.id).rendered(using: layout)
        guard case .and(.guard_, let body) = action.body else {
            Issue.record("Missing selected control guard")
            return
        }
        let actionLayout = try #require(layout.actions.first { $0.id == action.id })
        let verifiedDefinitions = try #require(program.verifiedDefinitions[action.id])
        let decoded = try #require(OrderedRHSPhysicalAction.decode(in: rendered.renderedModuleSource,
            action: actionLayout.renderedName, body: body, fields: layout.variables.filter { $0.declaration.origin == .source },
            counter: pc, destination: destination.description, program: program, assignmentTargets: targets,
            verified: verifiedDefinitions, comparison: comparison))
        let original = try #require(OrderedRHSPhysicalAction.overflowProbes(in: rendered,
            actionOrdinal: action.id.ordinal, paths: [decoded.action.captures], requiringNamedBefore: true))
        let probe = try #require(original.sites.first)
        let before = try #require(probe.before)
        #expect(probe.row > 1)
        let previous = before.name + " == " + before.body
        let dropped = before.name + " == (IF " + probe.failed.name + " THEN <<>> ELSE <<>>)"
        let changed = rendered.renderedModuleSource.replacingOccurrences(of: previous, with: dropped)
        #expect(changed != rendered.renderedModuleSource)
        #expect(OrderedRHSPhysicalAction.overflowProbes(inModule: changed,
            failureDeclarations: rendered.evaluationFailureDeclarations.map { $0 == previous ? dropped : $0 },
            actionOrdinal: action.id.ordinal, paths: [decoded.action.captures], requiringNamedBefore: true) == nil)
        #expect(String(decoding: proof.bytes, as: UTF8.self).contains("RHSWordObservesActualOutput(ghost,history)"))
        Attachment.record(Array(authored.module.utf8), named: authored.name + ".tla")
        Attachment.record(Array(proof.bytes), named: proof.name + ".tla")
        Attachment.record(Array(rendered.renderedModuleSource.utf8), named: name + ".tla")
        try #require(rendered.configuration.intrinsicInvariants.count == 1)
        let invariant = try #require(rendered.configuration.intrinsicInvariants.first)
        let wrongCFG = proof.configuration.replacingOccurrences(of: "INVARIANT " + invariant + "\n",
            with: "INVARIANT " + invariant + "_\n")
        #expect(wrongCFG != proof.configuration)
        #expect(OrderedRHSCFGProof.normalSelection(cfg: wrongCFG, intrinsicInvariants: [invariant]) == nil)
        Attachment.record(Array(proof.configuration.utf8), named: name + ".cfg")
        Attachment.record(Array(source.utf8), named: name + ".swift")
    }

    @Test("Implicit representation changes are explicit typed conversion nodes")
    func resolvesExplicitConversions() throws {
        let step = AtomicStep(model: .init(label: .init(name: "advance"), statements: [
            .set(target: .root("number"), value: .int(1)),
            .set(target: .root("sum"), value: .add(.variable("number"), .int(.max))),
        ]))
        let specification = TLASpec(name: "Conversions", variables: [
            .init(name: "number", initialization: .value(.int(1)), generatedSwiftType: "Number", origin: .source),
            .init(name: "sum", initial: .int(0)),
        ], actions: [.init(name: "advance", body: try AlgorithmLowerer.lowerAtomicStep(step, avoiding: ["number", "sum"]).action)], invariants: [
            .init(name: "Small", body: .lessThan(.variable("number"), .int(2)))
        ])
        let types = SourceTypeResolver(metadata: .init(enums: [.init(typeName: "Number", cases: [(name: "one", value: .int(1))])]))
        let inputs = try types.resolve(in: specification.compile())
        let program = try CompiledProgram(inputs: inputs)
        let predicate = try #require(program.behavior.invariants.first).predicate.expression
        let conversion = try #require(predicate.children.first)
        #expect(conversion.operation == .convert)
        #expect(conversion.resultType == .int)
        let source = try #require(conversion.children.first)
        #expect(source.resultType == .named("Number"))
        #expect(program.canProject(source: source.resultType, to: conversion.resultType))
        var formalValues: [CompiledValue] = [.integer(1)]
        try conversion.operation.apply(to: &formalValues, operandCount: 1)
        #expect(formalValues == [.integer(1)])
        let entry = try #require(program.layout.variables.first { $0.declaration.name == "number" })
        #expect(conversion.computation.operation == .stateVariable(entry.id))
        let action = try #require(program.behavior.actions.first)
        guard case .define(let first, let assigned, let rest) = action.body,
              case .define(_, let sum, _) = rest else {
            Issue.record("Expected the two scheduled assignment definitions")
            return
        }
        #expect(assigned.resultType == .named("Number"))
        #expect(sum.operation == .add)
        let read = try #require(sum.children.first)
        #expect(read.operation == .convert)
        #expect(read.resultType == .int)
        #expect(read.computation.resultType == assigned.resultType)
        #expect(read.computation.operation == .boundValue(first))
        #expect(program.integerReadComputation(read)?.operation == .boundValue(first))
        #expect(program.integerReadComputation(conversion)?.operation == .stateVariable(entry.id))
        let definitions = try #require(program.verifiedDefinitions[action.id])
        try #require(definitions.count == 2)
        #expect(definitions[1].value.hasSameOccurrence(as: sum))
        #expect(definitions[1].value.children.first?.computation.operation == .boundValue(definitions[0].binder))

        let original = try #require(inputs.semantics.behavior.actions.first)
        let stale = action.body.map { expression in
            guard expression.hasSameOccurrence(as: sum) else { return expression }
            return .init(operation: sum.operation, resultType: sum.resultType,
                children: [conversion, sum.children[1]])
        }
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolved(original,
                resolved: .init(id: action.id, bindings: action.bindings, body: stale),
                variableTypes: inputs.variableTypes, resolvedVariableTypes: program.variableTypes,
                resolvedBindingTypes: program.bindingTypes, projectedProgram: program)
        }
        let output = try program.renderModule()
        let actionName = try #require(program.layout.actions.first).renderedName
        let header = actionName + " == "
        let declaration = try #require(output.renderedModuleSource.split(separator: "\n").first { $0.hasPrefix(header) })
        let body = String(declaration.dropFirst(header.count))
        let before = try #require(output.evaluationFailureDeclarations.first { $0.hasPrefix("__SwiftTLAOverflowBefore0 == ") })
        let prior = try #require(program.binderNames[first])
        let checkedModule = try ConfiguredInt64.checkingModuleComponents(output.renderedModuleSource)
        let wire = try #require(checkedModule.wire)
        #expect(before.contains("(LET \(prior) == \(ConfiguredInt64.literal(1)) IN <<\(prior)>>)"))
        try StraightLineRenderedActionCheck.verify(action.body, rendered: wire.checkingView(body), layout: program.layout,
            binders: program.binderNames, moduleName: program.moduleName, required: true, enums: program.enums)
        let addWithPrior = "\(wire.add)(\(prior), "
        try #require(body.components(separatedBy: addWithPrior).count == 2)
        let wrongOperand = body.replacingOccurrences(of: addWithPrior, with: "\(wire.add)(\(ConfiguredInt64.literal(0)), ")
        let wrongView = try wire.checkingView(wrongOperand)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verify(action.body, rendered: wrongView, layout: program.layout,
                binders: program.binderNames, moduleName: program.moduleName, required: true, enums: program.enums)
        }

        var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "Conversions", program: program))
        let members = try emitter.machineMembers()
        let visitorName = "_visitUpdates\(action.id.ordinal)"
        let visitor = try #require(members.first { $0.as(FunctionDeclSyntax.self)?.name.text == visitorName })
        let parts = try emitter.actionFunctions(action)
        func verifyNative(_ declaration: DeclSyntax) throws {
            try verifyGeneratedActionWriteOutput(declaration, action: action.body, emitter: emitter, parts: parts.writes, conditions: parts.conditions,
                requireScalarLeaves: true, integerRepresentation: emitter.nativeIntegerRepresentation)
        }
        try verifyNative(visitor)
        let switchResult = "case .`one`: return 1"
        let rhsCase = try #require(visitor.description.range(of: switchResult))
        let catchCase = try #require(visitor.description.range(of: switchResult, options: .backwards))
        try #require(rhsCase != catchCase)
        let wrongPrefix = visitor.description.replacingCharacters(in: catchCase, with: "case .`one`: return 7")
        let wrongRecording = try #require(Parser.parse(source: wrongPrefix).statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyNative(wrongRecording)
            Issue.record("The native failure recorded a different preceding value")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.failures.1")
        }
        let changed = visitor.description.replacingCharacters(in: rhsCase, with: "case .`one`: return 7")
        let wrongSwitch = try #require(Parser.parse(source: changed).statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyNative(wrongSwitch)
            Issue.record("The emitted operand's switch changed a compiled integer")
        } catch let error as CompilationDiagnostic {
            #expect(error.path == "native.action.binding.1")
            #expect(error.actual.contains("expected 1, actual 7"))
        }
        let operand = emitter.binder(first)
        let rhsOperand = try #require(visitor.description.range(of: "})(\(operand))"))
        let redirected = visitor.description.replacingCharacters(in: rhsOperand, with: "})(state.state.number)")
        let wrongRead = try #require(Parser.parse(source: redirected).statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyNative(wrongRead)
            Issue.record("The emitted conversion read the entry field instead of the captured operand")
        } catch let error as CompilationDiagnostic {
            #expect(error.path == "native.action.binding.1")
            #expect(error.actual.contains("expected the conversion of \(operand)"))
        }
    }

    @Test("Controlled native action evidence checks integer case values in physical reads")
    func extractsControlledNamedIntegerReads() throws {
        let algorithm = Algorithm(model: .init(name: "ControlledConversions", components: [
            .shared(.init(root: "number", initialization: .value(.int(1)), swiftTypeName: "Number")),
            .shared(.init(root: "sum", initialization: .value(.int(0)), swiftTypeName: "Int")),
            .step(.init(label: .init(name: "advance"), statements: [
                .set(target: .root("number"), value: .int(1)),
                .set(target: .root("sum"), value: .add(.variable("number"), .int(.max))),
            ])),
            .step(.init(label: .init(name: "finish"), statements: [
                .set(target: .root("sum"), value: .add(.variable("number"), .int(1))),
            ])),
        ]))
        let specification = TLASpec("ControlledConversions") { algorithm }
        let types = SourceTypeResolver(metadata: .init(enums: [
            .init(typeName: "Number", cases: [(name: "one", value: .int(1)), (name: "seven", value: .int(7))]),
        ]))
        let (compilation, _) = try specification.compileRetainingSequentialControl(retainingSequentialAssignmentTargets: true)
        let program = try CompiledProgram(inputs: types.resolve(in: compilation))
        try #require(program.layout.programCounterID() != nil)
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "ControlledConversions", program: program))
        let native = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        let comparisons = compilation.orderedActionComparisons
        let proof = try nativeScalarActionDefinitions(native, program: program, comparisons: comparisons, retainingFailureSites: true)
        let first = try #require(proof.split(separator: "\n").first { $0.hasPrefix("NativeVisitor1ProjectedReads ==") })
        let second = try #require(proof.split(separator: "\n").first { $0.hasPrefix("NativeVisitor2ProjectedReads ==") })
        #expect(first.contains("operand |-> <<\"capture\", 1>>"))
        #expect(second.contains("operand |-> <<\"state\", \"number\">>"))
        let rank = try #require(native.range(of: "private static func _nativeValueRank"))
        let entry = try #require(native.range(of: "case .`one`: return 0", range: rank.upperBound..<native.endIndex))
        let wrongRank = native.replacingCharacters(in: entry, with: "case .`one`: return 1")
        #expect(throws: InitialFailureEvidenceError.self) {
            try nativeScalarActionDefinitions(wrongRank, program: program, comparisons: comparisons, retainingFailureSites: true)
        }
        let projected = "case .`one`: return 1"
        let changedCase = try #require(native.range(of: projected))
        let changed = native.replacingCharacters(in: changedCase, with: "case .`one`: return 9")
        #expect(throws: InitialFailureEvidenceError.self) {
            try nativeScalarActionDefinitions(changed, program: program, comparisons: comparisons, retainingFailureSites: true)
        }
        let formalProjection = "case .`one`: return SwiftTLA._nativeFormalInt(1)"
        let changedField = try #require(native.range(of: formalProjection))
        let wrongField = native.replacingCharacters(in: changedField,
            with: "case .`one`: return SwiftTLA._nativeFormalInt(9)")
        #expect(throws: CompilationDiagnostic.self) {
            try nativeScalarActionDefinitions(wrongField, program: program, comparisons: comparisons, retainingFailureSites: true)
        }
    }

    @Test("Local declaration scopes resolve directly to their typed executable body")
    func resolvesLocalDeclarationScopes() throws {
        let specification = TLASpec(name: "LocalScopes", variables: [], actions: [], invariants: [
            .init(name: "Valid", body: .letIn([], .letIn([
                LocalOperator("Valid", body: .value(.bool(true)))
            ], .recursiveCall("Valid", []))))
        ])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let predicate = try #require(program.behavior.invariants.first).predicate.expression
        guard case .call = predicate.operation else {
            Issue.record("Expected the resolved call without enclosing declaration scopes")
            return
        }
        #expect(predicate.resultType == .bool)
        #expect(program.functions.count == 1)
        let function = try #require(program.functions.first)
        #expect(function.body.operation == .value(.boolean(true)))
        let runtime = CompiledRuntime(program: program)
        let initial = try #require(try runtime.initialStates().first)
        #expect(try runtime.invariantHolds(try #require(program.behavior.invariants.first), in: initial))
    }

    @Test("Resolved calls execute during initialization")
    func initializesThroughResolvedCalls() throws {
        let source = TLASpec(name: "InitialCall", variables: [
            .init(name: "value", initialization: .expression(.letIn([
                LocalOperator("Seed", body: .int(3))
            ], .recursiveCall("Seed", []))), origin: .source)
        ], actions: [], invariants: [])
        let compilation = try source.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let states = try CompiledRuntime(program: program).initialStates()
        #expect(try states == CompiledRuntime(compilation: compilation).initialStates())
        #expect(try #require(states.first).value(for: .init(ordinal: 0)) == .integer(3))
    }

    @Test("Forwarded callbacks retain captured values across resolved calls")
    func forwardsResolvedCallbacks() throws {
        let callback = FormalOperator.lambda(.init(parameters: ["item"],
            body: .add(.variable("item"), .variable("offset"))))
        let source = TLASpec(name: "ForwardedCallback", variables: [], actions: [], invariants: [
            .init(name: "Result", body: .letValue("offset", .int(7), .equal(
                .operatorApplication(.reference("Forward", arity: 2), [
                    .operator(callback), .value(.int(2))
                ]), .int(9))))
        ], formalOperatorDefinitions: [
            .init(name: "Apply", parameters: [.operator("operation", arity: 1), .value("value")],
                body: .operatorApplication(.reference("operation", arity: 1), [.value(.variable("value"))])),
            .init(name: "Forward", parameters: [.operator("operation", arity: 1), .value("value")],
                body: .operatorApplication(.reference("Apply", arity: 2), [
                    .operator(.reference("operation", arity: 1)), .value(.variable("value"))
                ]))
        ])
        let compilation = try source.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let runtime = CompiledRuntime(program: program)
        let initial = try #require(try runtime.initialStates().first)
        #expect(try runtime.invariantHolds(try #require(program.behavior.invariants.first), in: initial))
    }

    @Test("Resolved actions share choice, binding, and simultaneous-update enumeration")
    func enumeratesResolvedActions() throws {
        let specification = TLASpec(name: "ResolvedActions", variables: [
            .init(name: "first", initial: .int(0)), .init(name: "second", initial: .int(1))
        ], actions: [.init(name: "choose", body:
            .or(
                .existsAction("choice", .value(.set([.int(2), .int(3)])),
                    .define("selected", .variable("choice"),
                        .ifElse(.value(.bool(true)),
                            .and(.assign(.named("first"), .variable("second")),
                                 .assign(.named("second"), .variable("selected"))),
                            .unchanged(.named("first"))))),
                .and(.guard_(.value(.bool(false))),
                     .assign(.named("first"), .divide(.value(.int(1)), .value(.int(0)))))))
        ], invariants: [])
        let compilation = try specification.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try #require(try runtime.initialStates().first)
        let resolved = try CompiledRuntime(program: program).successors(from: initial)
        let formal = try runtime.successors(from: initial)
        #expect(resolved.count == 2)
        #expect(resolved.map(\.state) == formal.map(\.state))
        #expect(resolved.map(\.arguments) == formal.map(\.arguments))
        #expect(resolved.map(\.action) == formal.map(\.action))
        let first = try #require(program.layout.variables.first?.id)
        let second = try #require(program.layout.variables.last?.id)
        #expect(try resolved.map { try $0.state.value(for: first) } == [.integer(1), .integer(1)])
        #expect(try resolved.map { try $0.state.value(for: second) } == [.integer(2), .integer(3)])
    }

    @Test("Native emission plans each execution and temporal function once")
    func plansReachableFunctions() throws {
        let count = Var<Int>("count", 0)
        let specification = TLASpec("FunctionPlanning") {
            Variable(count)
            FormalDefinition("Increment", parameters: [.value("value")],
                body: StateExpr.tupleAccess(.tupleLiteral([.variable("value"), .value(.int(1))]), 1) + 1)
            FormalDefinition("Positive", parameters: [.value("value")],
                body: StateExpr.tupleAccess(.tupleLiteral([.variable("value"), .value(.string("formal-only"))]), 1) > 0)
            Action("advance") { count.becomes(FormalCall("Increment", count)) }
            Action("reset") { count.becomes(FormalCall("Increment", 0)) }
            Always("PositiveCount", FormalCall("Positive", count))
        }
        let compilation = try specification.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        #expect(program.functions.count == 2)
        let property = try #require(program.behavior.temporalProperties.first)
        guard case .always(let predicate) = property.expression,
              case .call(let temporalFunction) = predicate.expression.operation else {
            Issue.record("Expected a resolved temporal function call")
            return
        }
        let model = try MacroCompilation(typeName: "FunctionPlanning",
            program: program)
        var emitter = NativeSwiftEmitter(model: model)
        #expect(emitter.functionPlans.isEmpty)
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(emitter.functionPlans.count == 2)
        #expect(emitter.functionPlans[temporalFunction] != nil)
        for ordinal in program.functions.indices {
            #expect(generated.components(separatedBy: "func _nativeOperatorBody\(ordinal)(").count == 2)
        }
        #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
    }

    @Test("Predicate dependencies retain transitive enabledness through resolution")
    func predicateEnablednessDependencies() throws {
        let specification = TLASpec(name: "InvariantDependencies", variables: [
            .init(name: "count", initial: .int(0))
        ], actions: [
            .init(name: "ready", body: .and(
                .guard_(.lessThan(.variable("count"), .value(.int(1)))), .unchanged(.named("count")))),
            .init(name: "advance", body: .and(
                .guard_(.enabledAction("ready")), .assign(.named("count"), .value(.int(1)))))
        ], invariants: [.init(name: "CanAdvance", body: .enabledAction("advance"))],
            temporalProperties: [.init(name: "AlwaysCanAdvance", expr: .always(.enabledAction("advance")))],
            constraints: [.init(.or(.equal(.variable("count"), .value(.int(0))), .not(.enabledAction("ready"))))])
        let compilation = try specification.compile()
        let ready = try #require(compilation.layout.testActionID(named: "ready"))
        let advance = try #require(compilation.layout.testActionID(named: "advance"))
        let invariant = try #require(compilation.semantics.behavior.invariants.first)
        #expect(invariant.predicate.enabledActions == [ready, advance])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let resolved = try #require(program.behavior.invariants.first)
        #expect(resolved.id == invariant.id)
        #expect(resolved.name == "CanAdvance")
        #expect(resolved.predicate.enabledActions == invariant.predicate.enabledActions)
        #expect(resolved.predicate.expression.resultType == .bool)
        #expect(compilation.semantics.behavior.constraint?.enabledActions == [ready])
        #expect(program.behavior.constraint?.enabledActions == [ready])
        let model = try MacroCompilation(typeName: "InvariantDependencies", program: program)
        var emitter = NativeSwiftEmitter(model: model)
        #expect(emitter.enabledActionIDs == [ready, advance])
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(!generated.contains("func _enabledActions"))
        for action in [ready, advance] {
            #expect(generated.contains("func _isEnabled\(action.ordinal)("))
            #expect(generated.contains("try Self._isEnabled\(action.ordinal)(in: state)"))
            #expect(generated.contains("func _visitUpdates\(action.ordinal)("))
        }
        #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
        let temporal = try #require(program.behavior.temporalProperties.first)
        guard case .always(let predicate) = temporal.expression else {
            Issue.record("Expected an always predicate")
            return
        }
        #expect(predicate.enabledActions == [ready, advance])
        #expect(predicate.expression.resultType == .bool)
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try #require(runtime.initialStates().first)
        #expect(try runtime.invariantHolds(invariant, in: initial))
        let successor = try #require(runtime.successors(for: advance, from: initial).first)
        #expect(try !runtime.invariantHolds(invariant, in: successor.state))
    }

    @Test("Enum emission uses resolved formal order rather than declaration order")
    func resolvedEnumOrdering() throws {
        let compilation = try TLASpec(name: "EnumOrdering", variables: [], actions: [], invariants: []).compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver(metadata: .init(enums: [
            .init(typeName: "Priority", cases: [(name: "high", value: .int(10)), (name: "low", value: .int(1))])
        ])).resolve(in: compilation))
        let model = try MacroCompilation(typeName: "EnumOrdering",
            program: program)
        let emitter = NativeSwiftEmitter(model: model)
        #expect(program.enums.cases["Priority"]?.map(\.name) == ["low", "high"])
        #expect(program.enums.domains["Priority"] == [.integer(1), .integer(10)])
        #expect(try emitter.literal(.integer(10), as: .named("Priority")) == "Priority.`high`")
        _ = try emitter.ordering(.named("Priority"))
        let ordering = try emitter.sharedHelperDeclarations().map(\.description).joined(separator: "\n")
        #expect(ordering.contains("case .`low`: return 0"))
        #expect(ordering.contains("case .`high`: return 1"))
    }

    @Test("Native model values use their declared identity in Swift and formal export")
    func readableModelValueEmission() throws {
        let specification = TLASpec(name: "ModelValues", variables: [
            .init(name: "selected", initialization: .value(.constant("nodeA")), origin: .compiler)
        ], actions: [], invariants: [])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "ModelValues", program: program))
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(generated.contains("enum _ModelValue"))
        #expect(generated.contains("case nodeA = \"nodeA\""))
        #expect(try emitter.literal(.constant("nodeA"), as: .modelValue) == "_ModelValue.nodeA")
        #expect(generated.contains("TLAValue.constant("))
    }

    @Test("Model value declarations include nested literals and referenced domains before emission")
    func modelValuesAreResolved() {
        let declarations = NativeTypeDeclarations(
            types: [.modelValue, .named("Choice"), .finite([.constant("finite")])],
            literals: [
                .function([.constant("key"): .tuple([.constant("nested")])]),
                .set([.constant("nested"), .constant("set")]),
                .record(.init([.init(key: .string("field"), value: .constant("record"))]))
            ],
            namedDomains: ["Choice": [.constant("named")], "Unused": [.constant("unused")]]
        )
        #expect(declarations.modelValueCases.keys.sorted() == ["finite", "key", "named", "nested", "record", "set"])
        #expect(declarations.modelValueCases["nested"] == "nested")
        #expect(declarations.modelValueCases["unused"] == nil)
    }

    @Test("Generated type declarations include nested fields once before emission")
    func nestedTypeDeclarations() {
        let finite = CompiledValueType.finite([.integer(1), .string("missing")])
        let record = CompiledValueType.record([.init(name: "value", type: .set(finite))])
        let union = CompiledValueType.union([.int, record])
        let declarations = NativeTypeDeclarations(types: [union, record, union], literals: [], namedDomains: [:])
        #expect(declarations.records == [record])
        #expect(declarations.unions == [union])
        #expect(declarations.finiteValues == [[.integer(1), .string("missing")]])
        #expect(declarations.names.count == 3)
    }

    @Test("Shared predicates emit one local function per checked expression")
    func sharedPredicateDeclarations() throws {
        let compilation = try TLASpec(name: "SharedPredicates", variables: [], actions: [], invariants: []).compile()
        let leaf = CompiledExpression(operation: .value(.boolean(true)),
            resultType: .bool, children: [])
        let root = CompiledExpression(operation: .and,
            resultType: .bool, children: [leaf, leaf])
        let behavior = CompiledBehavior(
            checkDeadlock: compilation.semantics.behavior.checkDeadlock,
            parameterDomains: [:],
            checkingRegisterInitializations: [:],
            validationScenarios: [],
            initializations: [], initialInvariant: nil,
            actions: [], enabledActionIndices: [], enabledActionDependencies: [:],
            invariants: [], reachabilityProperties: [], temporalProperties: [], fairness: compilation.semantics.behavior.fairness,
            fairnessProfiles: [],
            constraint: nil, actionConstraint: nil, assume: nil)
        let program = CompiledProgram(identity: compilation.identity, moduleMetadata: compilation.moduleMetadata,
            moduleImports: compilation.moduleImports, formalModuleReplacements: [],
            requiredStandardModules: compilation.requiredStandardModules, layout: compilation.layout,
            behavior: behavior, refinements: [], generatedRefinements: [], enums: .init(), projections: [], variableTypes: [:], checkingRegisterTypes: [:], bindingTypes: [:], binderNames: [:],
            functions: [], authoredAlgorithm: nil)
        let model = try MacroCompilation(typeName: "SharedPredicates",
            program: program)
        var emitter = NativeSwiftEmitter(model: model)
        let source = try emitter.booleanExpression(root, state: "state.", substitutions: [:], activeFunctions: [])
        #expect(source.components(separatedBy: "func _predicate0()").count == 2)
        #expect(source.components(separatedBy: "func _predicate1()").count == 2)
        #expect(source.contains("booleanAnd({ try _predicate0() }, { try _predicate0() })"))
        #expect(!Parser.parse(source: source).hasError)
    }

    @Test("Resolved call targets retain each specialization's types")
    func resolvedCallTypes() throws {
        let specification = TLASpec("CallTypes") {
            let number = Var<Int>("number")
            let flag = Var<Bool>("flag")
            Variable(number, 0)
            Variable(flag, false)
            FormalDefinition("Identity", parameters: [.value("value")], body: StateExpr.variable("value"))
            SwiftTLA.Action("update") {
                number.becomes(FormalCall("Identity", 1))
                flag.becomes(FormalCall("Identity", true))
            }
        }
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        var calls: [CompiledExpression] = []
        for action in program.behavior.actions {
            _ = action.map { expression in
                if case .call = expression.operation { calls.append(expression) }
                return expression
            }
        }
        #expect(calls.count == 2)
        #expect(Set(calls.map(\.resultType)) == [.int, .bool])
        for expression in calls {
            guard case .call(let target) = expression.operation else {
                Issue.record("A named operator must resolve to a function")
                continue
            }
            let function = program[target]
            #expect(function.parameters.map(\.type) == expression.children.map(\.resultType))
            #expect(function.resultType == expression.resultType)
        }
    }

    @Test("Models without actions omit unreachable dispatch methods")
    func actionlessModelsOmitDispatch() throws {
        let specification = TLASpec("StateOnly") {
            Variable(Var<Int>("count"), 0)
        }
        let compilation = try specification.compile()
        let model = try MacroCompilation(typeName: "StateOnly",
            program: CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        var emitter = NativeSwiftEmitter(model: model)
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(generated.contains("func enabledActions()"))
        #expect(!generated.contains("func isEnabled("))
        #expect(generated.contains("func successors()"))
        #expect(!generated.contains("func successors(for:"))
        #expect(!generated.contains("func send("))
        #expect(!generated.contains("switch action"))
    }

    @Test("Generated execution uses typed Swift without formal runtime machinery")
    func emittedMachineExecutesSwift() throws {
        let source = Parser.parse(source: """
        struct NativeCounter {
            struct State { var count = 0 }
            enum Step: String, CaseIterable, Sendable { case advance, Terminating }
            static var spec: TLASpec {
                #spec(State.self, actions: Step.self) { state in
                    let nativeCounter = Algorithm(label: "NativeCounter") {
                        While(Step.advance, true) {
                            Guard(state.count < 3)
                            Assign(state.count, to: state.count + 1)
                        }
                    }
                    nativeCounter
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try TLASpecVerifier.parseAndVerify(declaration)
        var emitter = NativeSwiftEmitter(model: model)
        let members = try emitter.machineMembers()
        let generated = members.map(\.description).joined(separator: "\n")
        for forbidden in ["Self.spec", ".compile()", "CompiledRuntime", "CompiledEvaluator",
                          "CompiledState", "CompiledValue", "Decoder", "_GeneratedMachineStorage"] {
            #expect(!generated.contains(forbidden), "Execution unexpectedly references \(forbidden)")
        }
        let exportMethods: Set<String> = ["formalProjection", "formalCall"]
        let execution = members.filter {
            guard let function = $0.as(FunctionDeclSyntax.self) else { return true }
            return !exportMethods.contains(function.name.text)
        }.map(\.description).joined(separator: "\n")
        for (extra, expectedNative) in [
            ("", true),
            ("\nlet unexpectedFormalValue: SwiftTLA.TLAValue = .int(0)", false),
            ("\nlet unexpectedFormalValue = SwiftTLA.TLAValue.int(0)", false)
        ] {
            let candidate = execution + extra
            if !expectedNative {
                #expect(candidate != execution)
                #expect(candidate.components(separatedBy: "unexpectedFormalValue").count == 2)
            }
            let syntax = Parser.parse(source: "struct Expansion {\n\(candidate)\n}")
            #expect(!syntax.hasError)
            let tokens = Array(syntax.tokens(viewMode: .sourceAccurate))
            let nativeOnly = tokens.enumerated().allSatisfy { index, token in
                token.tokenKind != .identifier("TLAValue") || (
                    tokens[..<index].suffix(2).map(\.text) == ["SwiftTLA", "."]
                    && [[".", "IntegerLiteralType"], [".", "BooleanLiteralType"],
                        [".", "StringLiteralType"]].contains(tokens.dropFirst(index + 1).prefix(2).map(\.text)))
            }
            #expect(nativeOnly == expectedNative)
        }
        #expect(!execution.contains("formalProjection("))
        #expect(!execution.contains("formalCall("))
        #expect(generated.contains("switch action"))
        #expect(generated.contains("guard"))
        #expect(!generated.contains("func _enabledActions"))
        #expect(!generated.contains("func _isEnabled"))
        #expect(!model.program.layout.actions.contains {
            $0.declaration.name == CompilerControlSymbol.terminatingAction.rawValue
        })
        let advance = try #require(model.program.layout.actions.first {
            $0.declaration.name == "advance"
        })
        #expect(!generated.contains("func isTerminated()"))
        #expect(generated.contains("func _visitUpdates\(advance.id.ordinal)("))
        #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
        print("native-code-generation model=counter declarations=\(members.count) sourceBytes=\(generated.utf8.count)")
    }

    @Test("Structural snapshot equality compares both sides of each field")
    func structuralSnapshotEqualityComparesBothOperands() throws {
        let source = Parser.parse(source: """
        struct SnapshotOperands {
            struct Packet: Hashable, Sendable {
                let count: Int
            }

            struct State { var count = 0 }
            enum Step: Hashable, Sendable { case advance(process: Int); case Terminating }

            static var spec: TLASpec {
                #spec(State.self, actions: Step.self) { state in
                    let algorithm = Algorithm(label: "SnapshotOperands") {
                        Each(Set<Int>([0]), scoped: { _, process in
                            let packet = process.localVar(initial: Packet(count: 0))
                            Do(Step.Label.advance) {
                                Assign(packet, to: Packet.expression(count: 1))
                                Assign(state.count, to: packet.count)
                                Stop()
                            }
                        })
                    }
                    algorithm
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try TLASpecVerifier.parseAndVerify(declaration)
        var emitter = NativeSwiftEmitter(model: model)
        let members = try emitter.machineMembers()
        let snapshot = try #require(members.first { $0.as(StructDeclSyntax.self)?.name.text == "Snapshot" })
        try verifySnapshotEqualityControls(snapshot, layout: emitter.snapshotEqualityLayout())
    }

    private func verifySnapshotEqualityControls(_ snapshot: DeclSyntax, layout: SnapshotEqualityLayout) throws {
        try verifyGeneratedSnapshotOutput(snapshot, layout: layout)

        let comparison = "lhs.state == rhs.state"
        let original = snapshot.description
        try #require(original.components(separatedBy: comparison).count == 2)
        let corrupted = original.replacingOccurrences(of: comparison, with: "lhs.state == lhs.state")
        Attachment.record(Array(original.utf8), named: "SnapshotOriginal.swift")
        let controlField = try #require(layout.hidden.first { $0.type.contains("_ControlLocation") })
        let field = "`\(controlField.name)`"
        let hiddenGuard = "guard (lhs.\(field) == rhs.\(field)) else { return false }"
        try #require(original.components(separatedBy: hiddenGuard).count == 2)
        let omitted = original.replacingOccurrences(of: hiddenGuard + "\n", with: "")
        try #require(omitted != original)
        let countGuard = "guard (lhs.`count` == rhs.`count`) else { return false }\n"
        try #require(original.components(separatedBy: countGuard).count == 2)
        let unconditionalRecord = original.replacingOccurrences(of: countGuard, with: "")

        let packetField = try #require(layout.hidden.first { $0.type.contains("SnapshotOperands.Packet") })
        let packet = "`\(packetField.name)`"
        let packetHelper = try #require(original.split(separator: "\n").first {
            $0.hasPrefix("guard _identityEqual") && $0.contains("(lhs.\(packet), rhs.\(packet))")
        })
        let inlinePacket = original.replacingOccurrences(of: String(packetHelper),
            with: "guard (lhs.\(packet) == rhs.\(packet)) else { return false }")

        for (text, name) in [
            (corrupted, "SnapshotSameOperand.swift"),
            (omitted, "SnapshotMissingControl.swift"),
            (unconditionalRecord, "SnapshotUnconditionalRecord.swift"),
            (inlinePacket, "SnapshotInlineNominalEquality.swift"),
        ] {
            Attachment.record(Array(text.utf8), named: name)
            let damage = Parser.parse(source: text)
            try #require(!damage.hasError)
            let changedSnapshot = try #require(damage.statements.first?.item.as(DeclSyntax.self))
            #expect(throws: CompilationDiagnostic.self, "\(name)") {
                try verifyGeneratedSnapshotOutput(changedSnapshot, layout: layout)
            }
        }
    }

    @Test("Generated snapshots retain every hidden control field")
    func emittedSnapshotRetainsHiddenState() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("GeneratedStateMachineFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "GeneratedAlgorithmCounter" })
        let model = try TLASpecVerifier.parseAndVerify(declaration)
        var emitter = NativeSwiftEmitter(model: model)
        let members = try emitter.machineMembers()
        let layout = try emitter.snapshotEqualityLayout()
        let hidden = try #require(layout.hidden.first)
        #expect(layout.hidden.count == 1)
        let snapshot = try #require(members.first { $0.as(StructDeclSyntax.self)?.name.text == "Snapshot" })
        let wrongSource = snapshot.description.replacingOccurrences(
            of: "let \(hidden.name): \(hidden.type)", with: "")
        #expect(wrongSource != snapshot.description)
        let wrong = Parser.parse(source: wrongSource).statements.first?.item.as(DeclSyntax.self)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedSnapshotOutput(wrong, layout: layout)
        }

        let recordSource = Parser.parse(source: try String(contentsOf: fixture.deletingLastPathComponent()
            .appendingPathComponent("GeneratedSwiftRecordFixtures.swift"), encoding: .utf8))
        let recordDeclaration = try #require(recordSource.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "GeneratedSwiftRecord" })
        let record = try TLASpecVerifier.parseAndVerify(recordDeclaration)
        var recordEmitter = NativeSwiftEmitter(model: record)
        let recordMembers = try recordEmitter.machineMembers()
        let recordSnapshot = try #require(recordMembers.first { $0.as(StructDeclSyntax.self)?.name.text == "Snapshot" })
        let recordLayout = try recordEmitter.snapshotEqualityLayout()
        try verifyGeneratedSnapshotOutput(recordSnapshot, layout: recordLayout)
        let stateField = "public let state: State"
        try #require(recordSnapshot.description.components(separatedBy: stateField).count - 1 == 1)
        let missingPublicState = recordSnapshot.description.replacingOccurrences(of: stateField, with: "")
        #expect(missingPublicState != recordSnapshot.description)
        let missingPublic = Parser.parse(source: missingPublicState).statements.first?.item.as(DeclSyntax.self)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedSnapshotOutput(missingPublic, layout: recordLayout)
        }
    }
    @Test("Finite union state preserves declared Swift alternatives without anonymous replacement")
    func finiteUnionPreservesDeclaredTypes() throws {
        let source = Parser.parse(source: """
        struct NativeUnion {
            enum Left: String, TLAValueType {
                case left
                var tlaValue: TLAValue { .constant(rawValue) }
            }
            enum Right: String, TLAValueType {
                case right
                var tlaValue: TLAValue { .constant(rawValue) }
            }
            enum Foreign: String, TLAValueType {
                case outside
                var tlaValue: TLAValue { .constant(rawValue) }
            }
            typealias Value = OneOf<Left, Right>
            struct State { var value: Value = Value.first(Left.left) }
            enum Step: String, CaseIterable, Sendable { case advance, Terminating }
            static var spec: TLASpec {
                #spec(State.self, actions: Step.self) { state in
                    let nativeUnion = Algorithm(label: "NativeUnion") {
                        Do(Step.advance) { Assign(state.value, to: Value.second(Pair<Right, Int>.literal(Expr<Right>(Right.right), Expr<Int>(1) / 0).first())) }
                    }
                    nativeUnion
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try TLASpecVerifier.parseAndVerify(declaration)
        var emitter = NativeSwiftEmitter(model: model)
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(generated.contains("OneOf<Left, Right>.second"))
        #expect(generated.contains("_NativeMachineOperations.divide"))
        let value = try #require(model.program.layout.variables.first { $0.declaration.name == "value" })
        #expect(model.program.variableTypes[value.id] == .oneOf(.named("Left"), .named("Right")))
        #expect(!NativeTypeDeclarations(model: model).finiteValues.contains([.constant("left"), .constant("right")]))
        let slot = try #require(nativeVariableSlots(model.program.layout)[value.id])
        #expect(generated.contains("var \(slot): OneOf<Left, Right>? = nil"))
        #expect(!generated.contains("case member_outside"))
        #expect(!generated.contains("public let value: _ModelValue"))
        #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
    }

}

extension NativeCodeGenerationTests {
    @Test("Nested predicates emit Swift that remains valid after macro formatting")
    func nestedPredicateEmission() throws {
        let leaf = StateExpr.forAll(.set(["ready"]), "member", .equal(.variable("count"), .int(0)))
        let predicate = (0..<8).reduce(leaf) { expression, _ in .and(leaf, expression) }
        let compilation = try TLASpec(
            name: "NestedPredicates",
            variables: [
                .init(name: "count", initialization: .value(.int(0)), origin: .compiler),
                .init(name: "result", initialization: .value(.bool(false)), origin: .compiler)
            ],
            actions: [.init(name: "evaluate", body: .assign(.named("result"), predicate))],
            invariants: []
        ).compile()
        let model = try MacroCompilation(
            typeName: "NestedPredicates",
            program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        )
        var emitter = NativeSwiftEmitter(model: model)
        let declarations = try emitter.machineMembers()
        for source in [declarations.map(\.description), declarations.map { $0.formatted().description }] {
            let syntax = Parser.parse(source: "struct Expansion {\n\(source.joined(separator: "\n"))\n}")
            #expect(!syntax.hasError, "\(ParseDiagnosticsGenerator.diagnostics(for: syntax).map(\.message))")
        }
    }

    @Test("Nested source updates preserve scoped variables through parentheses")
    func nestedSourceUpdates() throws {
        let update = (0..<12).reduce("state.count.expr") { expression, _ in "(\(expression) + 1)" }
        let source = Parser.parse(source: """
        struct NestedSource {
            struct State { var count = 0 }
            enum Step: String, CaseIterable, Sendable { case advance, Terminating }
            static var spec: TLASpec {
                #spec(State.self, actions: Step.self) { state in
                    let nestedSource = Algorithm(label: "NestedSource") {
                        Do(Step.advance) { Assign(state.count, to: \(update)) }
                    }
                    nestedSource
                }
            }
        }
        """)
        #expect(!source.hasError)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try TLASpecVerifier.parseAndVerify(declaration)
        let compilation = try parsedAuthoredStateSpec(declaration).compile()
        #expect(model.program.identity == compilation.identity)
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "advance"))
        let count = try #require(compilation.layout.testVariableID(named: "count"))
        let successor = try #require(try runtime.successors(for: action, from: initial).first)
        #expect(try successor.state.value(for: count) == .integer(12))
    }

    @Test("Nested state-dependent updates emit valid Swift")
    func nestedUpdateEmission() throws {
        let update = (0..<12).reduce(StateExpr.variable("count")) { expression, _ in
            .add(expression, .int(1))
        }
        let compilation = try TLASpec(
            name: "NestedUpdate",
            variables: [.init(name: "count", initialization: .value(.int(0)), origin: .compiler)],
            actions: [.init(name: "advance", body: .assign(.named("count"), update))],
            invariants: []
        ).compile()
        let model = try MacroCompilation(
            typeName: "NestedUpdate",
            program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        )
        var emitter = NativeSwiftEmitter(model: model)
        let members = try emitter.machineMembers()
        let generated = members.map(\.description).joined(separator: "\n")
        let syntax = Parser.parse(source: "struct Expansion {\n\(generated)\n}")
        let diagnostics = ParseDiagnosticsGenerator.diagnostics(for: syntax).map(\.message)
        #expect(!syntax.hasError, "\(diagnostics)")
    }
}
