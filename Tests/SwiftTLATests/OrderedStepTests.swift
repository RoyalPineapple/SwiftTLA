import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftBasicFormat
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
@testable import UpstreamParity

@Suite struct OrderedStepTests {
    @Test("Generated ordered writes retain the proved arithmetic and read order")
    func generatedOrderedWriteProofInput() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("OrderedStepFixtures.swift")
        let syntax = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "OrderedCopyModel" })
        let compiled = try TLASpecVerifier.parseAndVerify(declaration)
        let actions = compiled.program.behavior.actions
        let variable = try #require(compiled.program.layout.variables.first {
            $0.declaration.name == "x"
        })
        #expect(actions.count == 3)
        func captures(in node: CompiledActionExpr) -> [(BinderID, CompiledExpression)] {
            switch node {
            case .define(let id, let value, let body):
                return [(id, value)] + captures(in: body)
            case .and(let left, let right), .or(let left, let right),
                 .ifElse(_, let left, let right):
                return captures(in: left) + captures(in: right)
            case .existsAction(_, _, let body): return captures(in: body)
            case .assign, .unchanged, .guard_: return []
            }
        }
        for (index, action) in actions.prefix(2).enumerated() {
            let ordered = captures(in: action.body)
            guard ordered.count == 2 else {
                Issue.record("The ordered source step no longer has two captured writes")
                return
            }
            let first = ordered[0].0
            let firstValue = ordered[0].1
            let secondValue = ordered[1].1
            guard case .add = firstValue.operation,
                  firstValue.children.count == 2,
                  case .stateVariable(let read) = firstValue.children[0].operation,
                  case .value(.integer(1)) = firstValue.children[1].operation,
                  read == variable.id else {
                Issue.record("The ordered source step no longer lowers to the proved first addition")
                return
            }
            if index == 0 {
                guard case .boundValue(let copied) = secondValue.operation,
                      copied == first else {
                    Issue.record("The copy no longer reads the first checked result")
                    return
                }
            } else {
                guard case .add = secondValue.operation,
                      secondValue.children.count == 2,
                      case .boundValue(let prior) = secondValue.children[0].operation,
                      case .value(.integer(1)) = secondValue.children[1].operation,
                      prior == first else {
                    Issue.record("The second addition no longer reads the first checked result")
                    return
                }
            }
        }
        var emitter = NativeSwiftEmitter(model: compiled)
        let members = try emitter.machineMembers()
        let visitors = try ["_visitUpdates0", "_visitUpdates1", "_visitUpdates2"].map { name in
            try #require(members.first {
                $0.as(FunctionDeclSyntax.self)?.name.text == name
            })
        }
        let dispatch = try #require(members.first {
            $0.description.contains("private func _visitSuccessors(for action: Action,")
        })
        let formalCall = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "formalCall"
        })
        let projectedCall = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_formalCall"
        })
        let witness = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/OrderedCopySwiftVisitors.txt")
            .standardizedFileURL
        let expected = nativeWitnessSource(try String(contentsOf: witness, encoding: .utf8))
        func tokens(_ source: String) -> [String] {
            Parser.parse(source: source).tokens(viewMode: .sourceAccurate).map(\.text)
        }
        let actual = (visitors + [dispatch, formalCall, projectedCall]).map(\.description).joined(separator: "\n")
        #expect(tokens(actual) == tokens(expected))
        let wrongSecondRead = visitors[1].description.replacingOccurrences(
            of: "let _arithmetic0: \(nativeIntType) = ___atomic_2_2",
            with: "let _arithmetic0: \(nativeIntType) = state.state.x")
        #expect(wrongSecondRead != visitors[1].description)
        #expect(tokens(([
            visitors[0].description, wrongSecondRead, visitors[2].description,
            dispatch.description, formalCall.description, projectedCall.description
        ]).joined(separator: "\n")) != tokens(expected))
        let secondAction = actions[1]
        let emittedWrites = try emitter.actionFunctions(secondAction).writes
        try verifyGeneratedActionWriteOutput(visitors[1], action: secondAction.body, emitter: emitter, parts: emittedWrites)
        let wrongSecondVisitor = try #require(Parser.parse(source: wrongSecondRead)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyGeneratedActionWriteOutput(wrongSecondVisitor, action: secondAction.body, emitter: emitter, parts: emittedWrites)
            Issue.record("A generated addition reread pre-step state instead of its inherited operand")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.hasPrefix("native.action.binding."))
            #expect(diagnostic.expected == "the captured value reads its compiled source")
        }
        let wrongRoute = dispatch.description.replacingOccurrences(
            of: "Self._visitSuccessors1", with: "Self._visitSuccessors0")
        #expect(wrongRoute != dispatch.description)
        let routes = compiled.api.actions.map { api in
            (name: api.swiftIdentifier, id: api.compiledAction.ordinal,
             formalName: compiled.program.layout.actions[api.compiledAction.ordinal].renderedName)
        }
        let allActions = compiled.api.actions.map { api in
            (name: api.swiftIdentifier, id: api.compiledAction.ordinal,
             formalName: compiled.program.layout.actions[api.compiledAction.ordinal].renderedName,
             publicBindings: api.bindings.filter(\.isPublic).count)
        }
        let candidatePlans = compiled.api.actions.map { api in
            (name: api.swiftIdentifier,
             labels: api.bindings.filter(\.isPublic).map(\.swiftIdentifier))
        }
        try verifyGeneratedActionRoutingOutput(members, routes: routes, allActions: allActions,
            candidates: candidatePlans, configurationArguments: "", sharedFormalCall: compiled.supportsPublicActions)
        let wrongDispatch = try #require(Parser.parse(source: wrongRoute)
            .statements.first?.item.as(DeclSyntax.self))
        var wrongMembers = members
        let dispatchIndex = try #require(wrongMembers.firstIndex {
            $0.description.contains("private func _visitSuccessors(for action: Action,")
        })
        wrongMembers[dispatchIndex] = wrongDispatch
        do {
            try verifyGeneratedActionRoutingOutput(wrongMembers, routes: routes, allActions: allActions,
                candidates: candidatePlans,
                configurationArguments: "", sharedFormalCall: compiled.supportsPublicActions)
            Issue.record("A generated action routed to the wrong compiled visitor")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.hasPrefix("native.action.route."))
        }
        let support = packageRoot().appendingPathComponent("Sources/SwiftTLA")
        let operations = try String(contentsOf: support.appendingPathComponent("NativeMachineOperations.swift"), encoding: .utf8)
        let checking = try String(contentsOf: support.appendingPathComponent("CheckingContext.swift"), encoding: .utf8)
        func sendBinding(_ declarations: [DeclSyntax], runtime: String? = nil) throws -> Data {
            try nativePublicSendBinding(declarations.map { $0.formatted().description }.joined(separator: "\n"),
                operations: runtime ?? operations, checking: checking,
                module: "SwiftTLAOrderedAssignmentCatalogOrderedCopySendBinding", binding: "CatalogSendBinding",
                checkedActionHandles: allActions.map(\.name))
        }
        let actualSendBinding = try sendBinding(members)
        let append = "try visit { result.record($0) }"
        try #require(operations.components(separatedBy: append).count == 2)
        let losesSuccessor = operations.replacingOccurrences(of: append, with: "try visit { _ in }")
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try sendBinding(members, runtime: losesSuccessor)
        }
        #expect(!actualSendBinding.isEmpty)
        Attachment.record(Array(actualSendBinding), named: "OrderedCopySendBinding.tla")
        let wrapperIndex = try #require(members.firstIndex {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitSuccessors0"
        })
        let wrapper = members[wrapperIndex].description
        let wrongSnapshot = wrapper.replacingOccurrences(of: "try visit(updates.applying(to: state))",
            with: "try visit(state)")
        #expect(wrongSnapshot != wrapper)
        var wrongSnapshotMembers = members
        wrongSnapshotMembers[wrapperIndex] = try #require(
            Parser.parse(source: wrongSnapshot).statements.first?.item.as(DeclSyntax.self))
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try sendBinding(wrongSnapshotMembers)
        }

        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try sendBinding(wrongMembers)
        }
        let wrongSubject = dispatch.description.replacingOccurrences(of: "switch action", with: "switch Action.copy")
        #expect(wrongSubject != dispatch.description)
        wrongMembers[dispatchIndex] = try #require(Parser.parse(source: wrongSubject).statements.first?.item.as(DeclSyntax.self))
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try sendBinding(wrongMembers)
        }
        let wrongLabel = projectedCall.description.replacingOccurrences(
            of: "name: \"copy\"", with: "name: \"wrong\"")
        #expect(wrongLabel != projectedCall.description)
        let wrongFormalCall = try #require(Parser.parse(source: wrongLabel)
            .statements.first?.item.as(DeclSyntax.self))
        let formalIndex = try #require(wrongMembers.firstIndex {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_formalCall"
        })
        wrongMembers = members
        wrongMembers[formalIndex] = wrongFormalCall
        do {
            try verifyGeneratedActionRoutingOutput(wrongMembers, routes: routes, allActions: allActions,
                candidates: candidatePlans,
                configurationArguments: "", sharedFormalCall: compiled.supportsPublicActions)
            Issue.record("A generated action used the wrong formal label")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.label.copy")
        }
        let candidateIndex = try #require(members.firstIndex {
            $0.as(FunctionDeclSyntax.self)?.name.text == "actionCandidates"
        })
        let wrongCandidates = members[candidateIndex].description.replacingOccurrences(
            of: "try _visitActionCandidates { result.append($0) }",
            with: "try _visitActionCandidates { _ in }")
        #expect(wrongCandidates != members[candidateIndex].description)
        wrongMembers = members
        wrongMembers[candidateIndex] = try #require(Parser.parse(source: wrongCandidates)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyGeneratedActionRoutingOutput(wrongMembers, routes: routes, allActions: allActions,
                candidates: candidatePlans, configurationArguments: "", sharedFormalCall: compiled.supportsPublicActions)
            Issue.record("A generated candidate list discarded every action")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.candidates")
        }
        let visitorIndex = try #require(members.firstIndex {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitSuccessors"
                && $0.as(FunctionDeclSyntax.self)?.signature.parameterClause.parameters.last?.firstName.text
                    == "onEvaluationFailure"
        })
        let wrongEnumeration = members[visitorIndex].description.replacingOccurrences(
            of: "try _visitActionCandidates(_visitAction)",
            with: "try _visitActionCandidates { _ in }")
        #expect(wrongEnumeration != members[visitorIndex].description)
        wrongMembers = members
        wrongMembers[visitorIndex] = try #require(Parser.parse(source: wrongEnumeration)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyGeneratedActionRoutingOutput(wrongMembers, routes: routes, allActions: allActions,
                candidates: candidatePlans, configurationArguments: "", sharedFormalCall: compiled.supportsPublicActions)
            Issue.record("Generated checking ignored every action candidate")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.failureRouting")
        }
        let sourceIndex = try #require(members.firstIndex {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitActionCandidates"
        })
        let wrongSource = members[sourceIndex].description.replacingOccurrences(
            of: "try visit(.repeatWrites)", with: "try visit(.copy)")
        #expect(wrongSource != members[sourceIndex].description)
        wrongMembers = members
        wrongMembers[sourceIndex] = try #require(Parser.parse(source: wrongSource)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyGeneratedActionRoutingOutput(wrongMembers, routes: routes, allActions: allActions,
                candidates: candidatePlans, configurationArguments: "", sharedFormalCall: compiled.supportsPublicActions)
            Issue.record("Generated candidate traversal duplicated one action")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.candidateSource")
        }
        let sendIndex = try #require(members.firstIndex {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_applySelected"
        })
        let wrongSend = members[sendIndex].description.replacingOccurrences(
            of: "_execution = next", with: "_execution = _execution")
        #expect(wrongSend != members[sendIndex].description)
        wrongMembers = members
        wrongMembers[sendIndex] = try #require(Parser.parse(source: wrongSend)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyGeneratedActionRoutingOutput(wrongMembers, routes: routes, allActions: allActions,
                candidates: candidatePlans, configurationArguments: "", sharedFormalCall: compiled.supportsPublicActions)
            Issue.record("Generated send succeeded without applying its successor")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.send")
        }
        let collectorIndex = try #require(members.firstIndex {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_sendOutcome"
        })
        let original = members[collectorIndex].description
        try #require(original.components(separatedBy: "checking: &context, visit)").count == 2)
        let discarded = original.replacingOccurrences(of: "checking: &context, visit)", with: "checking: &context) { _ in }")
        try #require(discarded != original)
        wrongMembers = members
        wrongMembers[collectorIndex] = try #require(Parser.parse(source: discarded)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyGeneratedActionRoutingOutput(wrongMembers, routes: routes, allActions: allActions,
                candidates: candidatePlans, configurationArguments: "", sharedFormalCall: compiled.supportsPublicActions)
            Issue.record("Generated send discarded its callback")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.sendCollector")
        }
        let successorIndex = try #require(members.firstIndex {
            guard let method = $0.as(FunctionDeclSyntax.self) else { return false }
            return method.name.text == "_successors"
                && method.signature.parameterClause.parameters.first?.firstName.text == "for"
                && method.signature.parameterClause.parameters.count == 2
        })
        let wrongSuccessors = members[successorIndex].description.replacingOccurrences(
            of: "{ SwiftTLA._appendNativeOutcome(&result, $0) }", with: "{ _ in }")
        #expect(wrongSuccessors != members[successorIndex].description)
        wrongMembers = members
        wrongMembers[successorIndex] = try #require(Parser.parse(source: wrongSuccessors)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyGeneratedActionRoutingOutput(wrongMembers, routes: routes, allActions: allActions,
                candidates: candidatePlans, configurationArguments: "", sharedFormalCall: compiled.supportsPublicActions)
            Issue.record("Generated successors discarded the complete visited relation")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.successorRoute")
        }
    }

    @Test("Later reads observe earlier writes in one atomic transition")
    func orderedReadsAndRepeatedWrites() throws {
        var machine = try OrderedCopyModel.Machine.makeMachine()
        let initial = machine.snapshot
        let transitionBefore = machine.state
        try machine.send(.copy)
        let transitionAfter = machine.state
        #expect(transitionBefore.x == 1)
        #expect(transitionBefore.y == 0)
        #expect(transitionAfter.x == 2)
        #expect(transitionAfter.y == 2)
        let afterCopy = machine.snapshot
        let repeatedBefore = machine.state
        try machine.send(.repeatWrites)
        #expect(repeatedBefore == transitionAfter)
        #expect(machine.state.x == 4)
        #expect(machine.state.y == 2)
        let afterRepeat = machine.snapshot
        let initialMachines = try OrderedCopyModel.Machine.initialMachines()
        #expect(initialMachines.count == 1)
        #expect(initialMachines.first?.snapshot == initial)
        let graph = try ReachabilityGraph(
            initialMachines: initialMachines, maximumStates: 4)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 3)
        let copyEdges = try #require(graph.transitions[initial])
        #expect(copyEdges.count == 1)
        #expect(copyEdges.first?.action == .copy)
        #expect(copyEdges.first?.target == afterCopy)
        let repeatedEdges = try #require(graph.transitions[afterCopy])
        #expect(repeatedEdges.count == 1)
        #expect(repeatedEdges.first?.action == .repeatWrites)
        #expect(repeatedEdges.first?.target == afterRepeat)
        let terminatingEdges = try #require(graph.transitions[afterRepeat])
        #expect(terminatingEdges.count == 1)
        #expect(terminatingEdges.first?.action == .Terminating)
        #expect(terminatingEdges.first?.target == afterRepeat)
    }

    @Test("The public compiler retains overwritten direct copy captures and their targets")
    func overwrittenCopyTargetsBelongToTheirReturnedBinders() throws {
        func compileCopies(_ assignments: String) throws -> CompiledModel {
            try CompiledModel(source: """
                @TLAModel enum Copies {
                    struct State { var x = 1; var y = 2; var z = 3 }
                    enum Action: String, CaseIterable, Sendable { case copy, Terminating }
                    static var spec: TLASpec {
                        #spec(State.self, actions: Action.self) { state in
                            Algorithm("Copies") {
                                Do(Action.copy) {
                                    \(assignments)
                                }
                            }
                        }
                    }
                }
                """, declarationNamed: "Copies")
        }

        for first in ["x", "y"] {
            let model = try compileCopies("""
                Assign(state.\(first), to: state.z)
                Assign(state.x, to: state.z)
                Assign(state.y, to: state.z)
                """)
            let program = model.program
            let action = try #require(program.layout.actions.first { $0.declaration.name == "copy" })
            let definitions = try #require(program.verifiedDefinitions[action.id])
            let targets = try #require(model.sequentialAssignmentTargets[action.id])
            let returned = try definitions.map { definition in
                let target = try #require(targets[definition.binder])
                return program.layout.variables[target.ordinal].declaration.name
            }
            #expect(returned == [first, "x", "y"])
        }

        let model = try compileCopies("""
            Assign(state.x, to: state.z)
            Assign(state.y, to: state.x)
            Assign(state.y, to: state.z)
            """)
        let program = model.program
        let layout = try #require(program.layout.actions.first { $0.declaration.name == "copy" })
        let action = try #require(program.behavior.actions.first { $0.id == layout.id })
        let definitions = try #require(program.verifiedDefinitions[action.id])
        let control = try #require(program.layout.programCounterID())
        try #require(program.requiresOrderedIntOutput(action.id))
        try #require(definitions.count == 3)
        guard case .and(let entry, .define(let first, let firstValue,
            .define(let middle, let middleValue, .define(let last, let lastValue, let terminal)))) = action.body
        else {
            Issue.record("Expected three returned definitions under the entry guard")
            return
        }
        try #require(definitions.map(\.binder) == [first, middle, last])
        let returnedValues = [firstValue, middleValue, lastValue]
        try #require(zip(definitions, returnedValues).allSatisfy {
            $0.0.value.hasSameOccurrence(as: $0.1)
        })
        try #require(middleValue.operation == .boundValue(first))
        var middleIsUsed = false
        _ = terminal.map { expression in
            if expression.operation == .boundValue(middle) { middleIsUsed = true }
            return expression
        }
        try #require(!middleIsUsed)

        let original = CompiledAction(id: action.id, bindings: action.bindings, body: .and(entry,
            .define(first, definitions[0].original,
                .define(middle, definitions[1].original, .define(last, definitions[2].original, terminal)))))
        func verify(_ candidate: CompiledAction) throws {
            let verified = try StraightLineAssignmentCheck.verifyResolved(original, resolved: candidate,
                variableTypes: program.variableTypes, resolvedVariableTypes: program.variableTypes,
                resolvedBindingTypes: program.bindingTypes, orderedControl: control)
            try #require(verified?.map(\.binder) == [first, middle, last])
        }

        try verify(action)
        let omitted = CompiledAction(id: action.id, bindings: action.bindings,
            body: .and(entry, .define(first, firstValue, .define(last, lastValue, terminal))))
        do {
            try verify(omitted)
            Issue.record("Resolved verification accepted an omitted overwritten capture")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions[\(action.id.ordinal)].resolvedAssignments")
        }
    }

    private func nativeMemberSource(_ model: CompiledModel) throws -> String {
        let members = try model.nativeMembers()
        let source = members.map { $0.formatted().description }.joined(separator: "\n")
        let parsed = Parser.parse(source: source)
        try #require(!parsed.hasError)
        let emitted = members.flatMap { $0.tokens(viewMode: .sourceAccurate).map(\.text) }
        let decoded = parsed.tokens(viewMode: .sourceAccurate).map(\.text).filter { !$0.isEmpty }
        try #require(emitted.elementsEqual(decoded, by: { $0.utf8.elementsEqual($1.utf8) }))
        return source
    }

    @Test("An observed assignment overflow belongs to the compiled initial state")
    func overflowReceiptRequiresMatchingInitialState() throws {
        let fixture = packageRoot().appendingPathComponent("Sources/UpstreamParity/ValidationModels/OrderedOverflowModel.swift")
        let original = try String(contentsOf: fixture, encoding: .utf8)
        let literal = "9_223_372_036_854_775_806"
        try #require(original.components(separatedBy: literal).count == 2)
        let zero = original.replacingOccurrences(of: literal, with: "0")
        let name = String(describing: OrderedOverflowModel.self)
        let compiled = try CompiledModel(source: original, declarationNamed: name)
        let zeroModel = try CompiledModel(source: zero, declarationNamed: name)
        #expect(compiled.program.identity != zeroModel.program.identity)
        let native = try nativeMemberSource(compiled)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func prepare(_ source: String, nativeSource: String? = nil, to destination: URL) throws {
            try ArithmeticAssignmentEvidence.prepare(sourceSHA: String(repeating: "a", count: 40),
                authoredSource: Data(source.utf8), nativeSource: Data((nativeSource ?? native).utf8), to: destination)
        }

        try prepare(original, to: directory)
        let receipt = try Data(contentsOf: directory.appendingPathComponent("native-assignment-failure.json"))
        let failure = try JSONDecoder().decode(ArithmeticAssignmentFailureReceipt.self, from: receipt)
        #expect(failure.before.first { $0.name == "count" }?.value == .int(Int.max - 1))
        #expect(failure.site == 2)
        #expect(failure.completed == [.max])
        #expect(failure.operands == [.max, 1])

        let rejected = directory.appendingPathComponent("zero")
        #expect(throws: InitialFailureEvidenceError.mismatchedCompilationIdentity) {
            try prepare(zero, to: rejected)
        }
        #expect(!FileManager.default.fileExists(atPath: rejected.path))

        let wrongAlias = directory.appendingPathComponent("wrong-alias")
        let stateAlias = "typealias State = OrderedOverflowModel.State"
        try #require(native.components(separatedBy: stateAlias).count == 2)
        let wrongNative = native.replacingOccurrences(of: stateAlias,
            with: "typealias State = UnrelatedModel.State")
        try #require(!Parser.parse(source: wrongNative).hasError)
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try prepare(original, nativeSource: wrongNative, to: wrongAlias)
        }
        #expect(!FileManager.default.fileExists(atPath: wrongAlias.path))

        let flatCapture = directory.appendingPathComponent("flat-capture")
        let machine = try #require(Parser.parse(source: native).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "Machine" })
        let flattened = machine.memberBlock.members.map { $0.decl.formatted().description }.joined(separator: "\n")
        try #require(!Parser.parse(source: flattened).hasError)
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try prepare(original, nativeSource: flattened, to: flatCapture)
        }
        #expect(!FileManager.default.fileExists(atPath: flatCapture.path))
    }

    @Test("Each authored ordered action supplies proof for its own control transfer")
    func orderedActionsSupplySelectedProofs() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("OrderedStepFixtures.swift")
        let authored = try Data(contentsOf: fixture)
        let spec = try syntaxSource(OrderedCopyModel.self, in: "OrderedStepFixtures.swift")
        let compiled = try compiledFixture(OrderedCopyModel.self, in: "OrderedStepFixtures.swift")
        let proofs = try [OrderedCopyModel.Action.copy, .repeatWrites].map { step in
            try ArithmeticAssignmentEvidence.translation(authoredSource: authored,
                modelName: String(describing: OrderedCopyModel.self), spec: spec,
                sourceAction: step.rawValue)
        }

        let body = String(decoding: authored, as: UTF8.self)
        let increment = "state.x += 1"
        #expect(body.components(separatedBy: increment).count == 3)
        let replacement = try #require(body.range(of: increment))
        let wrong = body.replacingCharacters(in: replacement, with: "state.x = 1")
        #expect(throws: InitialFailureEvidenceError.mismatchedCompilationIdentity) {
            try ArithmeticAssignmentEvidence.translation(authoredSource: Data(wrong.utf8),
                modelName: String(describing: OrderedCopyModel.self), spec: spec,
                sourceAction: OrderedCopyModel.Action.repeatWrites.rawValue)
        }

        #expect(proofs.map(\.actionOrdinal) == [0, 1])
        #expect(proofs.map(\.sourceContinuation) == ["repeatWrites", nil])
        #expect(Set(proofs.map { $0.source.name }).count == proofs.count)
        #expect(Set(proofs.map { $0.output.name }).count == proofs.count)
        let rendered = try #require(proofs.first).rendered
        let native = try nativeMemberSource(compiled)
        let catalog = try ArithmeticAssignmentEvidence.catalogProof(for: rendered, translations: proofs, nativeSource: native)
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try ArithmeticAssignmentEvidence.catalogProof(for: rendered, translations: Array(proofs.dropLast()))
        }
#if compiler(>=6.2)
        let actual = rendered.tlaBundle.root
        Attachment.record(Array(authored), named: fixture.lastPathComponent)
        let cfg = try #require(actual.cfg)
        let configured = try #require(catalog.configured)
        Attachment.record(Array(actual.tla.utf8), named: "\(actual.name).tla")
        Attachment.record(Array(cfg.utf8), named: "\(actual.name).cfg")
        Attachment.record(Array(catalog.bytes), named: "\(catalog.name).tla")
        Attachment.record(Array(configured.bytes), named: "\(configured.name).tla")
        for dependency in catalog.dependencies {
            Attachment.record(Array(dependency.bytes), named: "\(dependency.name).tla")
        }
        Attachment.record(Array(native.utf8), named: "OrderedCopyNativeMembers.swift")
        for proof in proofs {
            Attachment.record(Array(proof.source.bytes), named: "\(proof.source.name).tla")
            Attachment.record(Array(proof.output.bytes), named: "\(proof.output.name).tla")
        }
#else
        _ = catalog
#endif
    }

    @Test("The checked repeated-write module matches normalized generated TLA")
    func renderedRepeatedWriteProofInput() throws {
        let rendered = try compiledFixture(OrderedCopyModel.self, in: "OrderedStepFixtures.swift").render().tlaBundle.root.tla
        let proofInput = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/OrderedCopy.tla")
            .standardizedFileURL
        let checkedModule = try String(contentsOf: proofInput, encoding: .utf8)
        #expect(Int.min <= -2_000_000_000 && 2_000_000_000 <= Int.max)
        let physicalModule = try ConfiguredInt64.checkingModuleComponents(rendered)
        _ = try #require(physicalModule.wire)
        let normalized = physicalModule.view
            .replacingOccurrences(of: "EXTENDS Integers, FiniteSets, Sequences\n\n\nVARIABLES",
                with: "EXTENDS Integers, FiniteSets, Sequences\n\nCONSTANTS OrderedIntMin, OrderedIntMax\n\nVARIABLES")
            .replacingOccurrences(of: TLAValue.int(.min).description, with: "OrderedIntMin")
            .replacingOccurrences(of: TLAValue.int(.max).description, with: "OrderedIntMax")
        #expect(normalized == checkedModule)
    }

    @Test("A later checked addition reports the failing operands")
    func laterAdditionFailure() throws {
        var machine = try OrderedOverflowModel.Machine.makeMachine()
        let before = machine.snapshot
        let reason = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
        #expect(throws: reason) {
            try machine.successors(for: .advance)
        }
        #expect(throws: reason) {
            try machine.successor(for: .advance, matching: before)
        }
        #expect(throws: reason) {
            try machine.send(.advance)
        }
        #expect(machine.snapshot == before)

        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        context.startRecordingOrderedIntAssignmentFailures()
        var failures: [NativeMachineEvaluationError] = []
        let found = try machine.visitValidationOutcomes(checking: &context, { _, _ in true },
            onEvaluationFailure: { action, reason in
                #expect(action == .advance)
                failures.append(reason)
                return true
            })
        #expect(!found)
        #expect(failures == [reason])
        let observations = try #require(context.orderedIntAssignmentFailures)
        #expect(observations.count == 1)
        let observation = try #require(observations.first)
        #expect(observation.actionOrdinal == 0)
        #expect(observation.assignmentOrdinal == 2)
        #expect(observation.preceding == [Int.max])
        #expect(observation.reason == reason)

        let rendered = try compiledFixture(OrderedOverflowModel.self, in: "../../Sources/UpstreamParity/ValidationModels/OrderedOverflowModel.swift").render()
        let lines = try ConfiguredInt64.checkingModuleView(rendered.tlaBundle.root.tla).split(separator: "\n")
        let laterFailure = try #require(lines.first { $0.hasPrefix("__SwiftTLAOverflowFailure0_1 ==") })
        let operands = try #require(lines.first { $0.hasPrefix("__SwiftTLAOverflowOperands0_1 ==") })
        #expect(laterFailure.contains("LET __atomic_0 == (count + 1)"))
        #expect(operands.contains("<<__atomic_0, 1>>"))
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))

        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(OrderedOverflowModel.self, in: "../../Sources/UpstreamParity/ValidationModels/OrderedOverflowModel.swift")))
        let action = try #require(program.behavior.actions.first)
        let output = try program.renderModule()
        let checked = try ConfiguredInt64.checkingModuleComponents(output.renderedModuleSource)
        let declarations = try output.evaluationFailureDeclarations.map {
            try checked.wire?.checkingView($0) ?? $0
        }
        let name = try #require(program.layout.actions.first?.renderedName)
        let header = "\(name) == "
        let body = try #require(checked.view.split(separator: "\n")
            .first { $0.hasPrefix(header) }?.dropFirst(header.count))
        try StraightLineRenderedActionCheck.verifyDeclaration(action, named: name,
            body: String(body), module: checked.view,
            layout: program.layout, binders: program.binderNames,
            failureDeclarations: declarations)
        for prefix in ["__SwiftTLAOverflowFailure0 == ",
                       "__SwiftTLAOverflowFailure0_1 == ",
                       "__SwiftTLAOverflowOperands0_1 == ",
                       "__SwiftTLAAnyEvaluationFailure0 == "] {
            let original = try #require(declarations.first {
                $0.hasPrefix(prefix)
            })
            let changed = "\(prefix)FALSE"
            #expect(throws: CompilationDiagnostic.self) {
                try StraightLineRenderedActionCheck.verifyDeclaration(action, named: name,
                    body: String(body),
                    module: checked.view.replacingOccurrences(of: original, with: changed),
                    layout: program.layout, binders: program.binderNames,
                    failureDeclarations: declarations.map {
                        $0 == original ? changed : $0
                    })
            }
        }
        let omitted = try #require(declarations.first {
            $0.hasPrefix("__SwiftTLAOverflowFailure0_1 == ")
        })
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verifyDeclaration(action, named: name,
                body: String(body),
                module: checked.view.replacingOccurrences(of: "\(omitted)\n", with: ""),
                layout: program.layout, binders: program.binderNames,
                failureDeclarations: declarations.filter { $0 != omitted })
        }
    }

    @Test("Resolving a controlled assignment retains its earlier write as a read")
    func resolvedControlledAssignmentReadIdentity() throws {
        var specification = try syntaxSource(OrderedOverflowModel.self, in: "../../Sources/UpstreamParity/ValidationModels/OrderedOverflowModel.swift")
        specification.variables.append(.init(name: "untouched", initialization: .value(.set([.int(7)])),
            generatedSwiftType: "Set<Int>", origin: .source))
        let inputs = try SourceTypeResolver().resolve(in: specification.compile())
        let program = try CompiledProgram(inputs: inputs)
        let original = try #require(inputs.semantics.behavior.actions.first)
        let resolved = try #require(program.behavior.actions.first { $0.id == original.id })
        try #require(program.requiresOrderedIntOutput(resolved.id))
        let control = try #require(program.layout.programCounterID())
        let entryValue = try #require(program.layout.variables.first { $0.declaration.name == "count" })
        let untouched = try #require(program.layout.variables.first { $0.declaration.name == "untouched" })
        #expect(program.variableTypes[untouched.id] == .set(.int))
        func verify(_ candidate: CompiledAction) throws {
            try StraightLineAssignmentCheck.verifyResolved(original, resolved: candidate,
                variableTypes: inputs.variableTypes, resolvedVariableTypes: program.variableTypes,
                resolvedBindingTypes: program.bindingTypes, orderedControl: control)
        }
        let matched = try #require(program.verifiedDefinitions[resolved.id])
        try #require(matched.count == 2)
        #expect(matched[0].value.children.first?.operation == .stateVariable(entryValue.id))
        #expect(matched[1].value.children.first?.operation == .boundValue(matched[0].binder))
        #expect(matched[0].binder != matched[1].binder)

        var replaced = false
        let stale = resolved.body.map { expression in
            guard !replaced, expression.operation == .add, let read = expression.children.first,
                  case .boundValue = read.operation else { return expression }
            replaced = true
            var children = expression.children
            children[0] = .init(operation: .stateVariable(entryValue.id), resultType: read.resultType, children: [])
            return .init(operation: expression.operation, resultType: expression.resultType, children: children)
        }
        try #require(replaced)
        do {
            try verify(.init(id: resolved.id, bindings: resolved.bindings, body: stale))
            Issue.record("The resolver check accepted a stale entry-state read")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions[\(resolved.id.ordinal)].resolvedAssignments")
        }
    }

    @Test("Nested checked additions retain the selected failure in both outputs")
    func nestedAdditionFailure() throws {
        let machine = try NestedAdditionOverflowModel.Machine.makeMachine()
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.successors(for: .advance)
        }

        let rendered = try compiledFixture(NestedAdditionOverflowModel.self, in: "OrderedStepFixtures.swift").render()
        let definitions = try ConfiguredInt64.checkingModuleView(rendered.tlaBundle.root.tla).split(separator: "\n")
        #expect(definitions.filter { $0.hasPrefix("__SwiftTLAOverflowFailure") }.count == 2)
        #expect(definitions.contains { $0.hasPrefix("__SwiftTLAOverflowOperands0_1 ==") && $0.contains("count + 1") })
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))

        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(NestedAdditionOverflowModel.self, in: "OrderedStepFixtures.swift")))
        let action = try #require(program.behavior.actions.first)
        let output = try program.renderModule()
        let checked = try ConfiguredInt64.checkingModuleComponents(output.renderedModuleSource)
        let declarations = try output.evaluationFailureDeclarations.map {
            try checked.wire?.checkingView($0) ?? $0
        }
        let renderer = CompiledTLARenderer(moduleName: program.moduleName,
            reservedNames: [], layout: program.layout,
            bindings: .init(binders: program.binderNames), operators: .init(),
            actions: program.behavior.actions, functions: program.functions,
            enums: program.enums, parameterDomains: program.behavior.parameterDomains)
        let name = try #require(program.layout.actions.first?.renderedName)
        let header = "\(name) == "
        let body = try #require(checked.view.split(separator: "\n")
            .first { $0.hasPrefix(header) }?.dropFirst(header.count))
        try StraightLineRenderedActionCheck.verifyDeclaration(action, named: name,
            body: String(body), module: checked.view,
            layout: program.layout, binders: program.binderNames,
            failureDeclarations: declarations)
        for prefix in ["__SwiftTLAOverflowFailure0_1 == ",
                       "__SwiftTLAAnyEvaluationFailure0 == "] {
            let original = try #require(declarations.first {
                $0.hasPrefix(prefix)
            })
            let changed = "\(prefix)FALSE"
            let wrongModule = checked.view.replacingOccurrences(of: original, with: changed)
            let wrongDeclarations = declarations.map { $0 == original ? changed : $0 }
            #expect(wrongModule != checked.view)
            #expect(wrongDeclarations != declarations)
            #expect(throws: CompilationDiagnostic.self) {
                try StraightLineRenderedActionCheck.verifyDeclaration(action, named: name,
                    body: String(body), module: wrongModule, layout: program.layout,
                    binders: program.binderNames, failureDeclarations: wrongDeclarations)
            }
        }
        try StraightLineRenderedActionCheck.verifyEvaluationSelection(program.behavior,
            module: checked.view,
            failureDeclarations: declarations,
            evaluationInvariant: "__SwiftTLAEvaluationOK",
            configuration: output.configuration, renderer: renderer)
        let selection = try #require(declarations.first {
            $0.hasPrefix("__SwiftTLAEvaluationOK == ")
        })
        let omittedFailure = "__SwiftTLAEvaluationOK == TRUE"
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verifyEvaluationSelection(program.behavior,
                module: checked.view.replacingOccurrences(of: selection, with: omittedFailure),
                failureDeclarations: declarations.map {
                    $0 == selection ? omittedFailure : $0
                },
                evaluationInvariant: "__SwiftTLAEvaluationOK",
                configuration: output.configuration, renderer: renderer)
        }
    }

    @Test("Choices and following statements read their current branch values")
    func orderedChoice() throws {
        let machine = try OrderedGuardModel.Machine.makeMachine()
        let successors = try machine.successors(for: .choose)
        #expect(successors.count == 1)
        let next = try #require(successors.first)
        #expect(next.state.value == 2)
        #expect(next.state.copied == 2)
    }

    @Test("A later blocked guard discards every earlier write")
    func blockedBranchDoesNotCommit() throws {
        var machine = try OrderedBlockedModel.Machine.makeMachine()
        let before = machine.snapshot
        #expect(try machine.successors(for: .advance).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) {
            try machine.send(.advance)
        }
        #expect(machine.snapshot == before)
    }
    @Test("Assertions read the value at their position in the step")
    func assertionReadsUpdatedValue() throws {
        let graph = try ReachabilityGraph(
            initialMachines: OrderedAssertionModel.Machine.initialMachines(), maximumStates: 4)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 2)
    }

    @Test("a failing algorithm assertion is a generated safety violation")
    func failingAssertionIsChecked() throws {
        guard case .counterexample(let result) = try ReachabilityGraph.check(
            initialMachines: FailingAssertionModel.Machine.initialMachines(), maximumStates: 2) else {
            Issue.record("Expected an assertion counterexample")
            return
        }
        guard case .invariant(let property) = try #require(result.violations.first) else {
            Issue.record("Expected the assertion to be checked as an invariant")
            return
        }
        #expect(FailingAssertionModel.Machine.formalPropertyNames[property] == "__pcal_assert_0")
        #expect(result.trace.count == 1)
    }

    @Test("Procedure arguments capture earlier writes in the caller")
    func callReadsUpdatedValue() throws {
        let scenario = try #require(OrderedCallModel.Machine.validationScenarios().first)
        let graph = try scenario.explore(maximumStates: 8)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.keys.contains { $0.state.output == 7 })
        #expect(graph.transitions.keys.allSatisfy { $0.state.output == 0 || $0.state.output == 7 })
        let run = try NativeScenarioRun(scenario, maximumStates: 8)
        try run.validateExpectations()
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.actions.contains { $0.sourceName == "procedure.copy.enter" && $0.emittedBaseName == "enter" })
        let emitted = Set(rendered.actions.map(\.emittedInvocationName))
        for transitions in graph.transitions.values {
            for transition in transitions {
                #expect(emitted.contains(try graph.formalCall(for: transition.action).description))
            }
        }
        _ = try rendered.plusCalBundle()
    }

    @Test("Ordinary let captures at its declaration and preserves shadowed values")
    func savedValuesAreStable() throws {
        var machine = try SavedStepValueModel.Machine.makeMachine()
        try machine.send(.advance)
        #expect(machine.state.count == 4)
        #expect(machine.state.copied == 3)
        let graph = try ReachabilityGraph(
            initialMachines: SavedStepValueModel.Machine.initialMachines(), maximumStates: 4)
        #expect(graph.safetyViolations.isEmpty)

        let compilation = try syntaxSpecification(SavedStepValueModel.self, in: "OrderedStepFixtures.swift")
        let initial = try firstCompiledState(in: compilation)
        let next = try #require(try compiledSuccessors(
            named: "advance", arguments: [], in: compilation, from: initial).first)
        #expect(try renderedValue(named: "count", in: next, compilation: compilation) == .int(4))
        #expect(try renderedValue(named: "copied", in: next, compilation: compilation) == .int(3))
    }

}
