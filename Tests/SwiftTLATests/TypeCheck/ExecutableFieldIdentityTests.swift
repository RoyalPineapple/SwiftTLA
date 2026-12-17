import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLAModelExpansion
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct ExecutableFieldIdentityTests {
    private typealias Source = ExecutableFieldIdentityFixtures

    @Test("The live macro's send and visitor copy the selected write and retain the ordered overflow prefix")
    func externalClient() throws {
        let run = try runExternalGeneratedConsumer(files: [("Model.swift", Source.model), ("Client.swift", Source.client)])
        try #require(run.status == 0, "\(run.output)")
        #expect(run.output.split(whereSeparator: \.isNewline).map(String.init) == [
            "entry 0 copied 1 failure 3 [19, \(Int.max)]",
            "entry 8 copied 9 failure 3 [19, \(Int.max)]"
        ])
    }

    @Test("The production projection validator rejects missing, duplicate and same-type relabeled fields")
    func fieldProjectionMutations() throws {
        let authored = try modelDeclaration(in: Source.model, name: Source.modelName)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let source = try expandedModel(Source.model)
        let model = try modelDeclaration(in: source, name: Source.modelName)
        try FieldIdentityProjection.validate(in: model, for: compilation)

        let state = try #require(model.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "State" })
        let markers = state.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
            .filter { $0.name.text.hasPrefix("_SwiftTLAField") }
        try #require(markers.count == 6)
        let first = try projection(in: markers[0])
        let second = try projection(in: markers[1])
        try #require(first.trimmedDescription == "state.first")
        try #require(second.trimmedDescription == "state.second")
        let swappedSecond = replacing(second, with: "state.first", in: source)
        let swapped = replacing(first, with: "state.second", in: swappedSecond)
        let swiftAlone = try compileExpansion(swapped)
        try #require(swiftAlone.status == 0, "\(swiftAlone.output)")
        let wrongDestination = try destination(in: markers[1])
        try #require(wrongDestination.trimmedDescription == "state.second")

        let copy = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "copyTwin" }).id.ordinal
        let uses = try stepUses(named: "_step\(copy)", in: source, modelName: Source.modelName)
        let marker = try #require(uses.argument(in: "_nativeCaptureField", spelling: "State.\(markers[0].name.text).self"))
        let publisher = try #require(uses.publication("_write2"))
        let otherPublisher = try #require(uses.publication("_write0"))
        let receiver = try #require(publisher.arguments.first { $0.label?.text == "to" }).expression
        let mutants = [
            (replacing(markers[0], with: "", in: source), "expected one marker per stored field"),
            (replacing(markers[1].name, with: markers[0].name.text, in: source), "wrong marker for 'second'"),
            (swapped, "projection must read 'state.first' directly"),
            (replacing(first, with: "(state.first)", in: source), "projection must read 'state.first' directly"),
            (replacing(wrongDestination, with: "state.first", in: source), "destination must assign 'value' directly to 'state.second'"),
            (replacing(marker, with: "State.\(markers[1].name.text).self", in: source), "must capture its own field of the original State"),
            (replacing(publisher, with: otherPublisher.trimmedDescription, in: source), "terminal write must use its last write position"),
            (replacing(receiver, with: "&anotherState", in: source), "terminal write must use its last write position")
        ]
        for (text, diagnostic) in mutants {
            let mutant = try modelDeclaration(in: text, name: Source.modelName)
            do {
                try FieldIdentityProjection.validate(in: mutant, for: compilation)
                Issue.record("Accepted generated State mutation: \(diagnostic)")
            } catch let error as SourceParseDiagnostic {
                #expect(error.message.contains(diagnostic), "\(error)")
            }
        }
    }

    @Test("The typed turn cannot publish or directly assign to its read-only input")
    func restrictedWriteDestinations() throws {
        let name = "FieldIdentityCounter"
        let authored = try modelDeclaration(in: Source.counter, name: name)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let id = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "tick" }).id
        let count = try #require(compilation.program.layout.variables.first { $0.declaration.name == "count" }).id
        let spare = try #require(compilation.program.layout.variables.first { $0.declaration.name == "spare" }).id
        let plan = try #require(compilation.fieldIdentityPlans[id])
        let intended = try #require(plan.markers[count])
        let readOnly = try #require(plan.markers[spare])
        try #require(plan.entryReads.contains(spare) && plan.terminal[spare] == nil)
        let countWrite = try #require(plan.terminal[count])
        let source = try expandedModel(Source.counter)
        let baseline = try compileExpansion(source)
        try #require(baseline.status == 0, "\(baseline.output)")
        try FieldIdentityProjection.validate(in: modelDeclaration(in: source, name: name), for: compilation)

        let uses = try stepUses(named: "_step\(id.ordinal)", in: source, modelName: name)
        let publish = try #require(uses.publication("_write\(countWrite)"))
        let at = try #require(publish.arguments.first { $0.label?.text == "at" }?.expression.as(MemberAccessExprSyntax.self))
        let writeType = try #require(at.base?.as(GenericSpecializationExprSyntax.self))
        let field = try #require(writeType.genericArgumentClause.arguments.first?.argument.as(MemberTypeSyntax.self))
        try #require(field.name.text == intended)
        let retargeted = replacing(field.name, with: readOnly, in: source)
        let rejected = try compileExpansion(retargeted)
        #expect(rejected.status != 0, "\(rejected.output)")
        #expect(rejected.output.contains("error:") && rejected.output.contains("_nativePublishField")
                && rejected.output.contains(intended) && rejected.output.contains(readOnly), "\(rejected.output)")

        let rawWrite = replacing(publish, with: "state.spare = 88\n\(publish.trimmedDescription)", in: source)
        let typed = try compileExpansion(rawWrite)
        try #require(typed.status == 0, "\(typed.output)")
        let corrupted = try modelDeclaration(in: rawWrite, name: name)
        do {
            try FieldIdentityProjection.validate(in: corrupted, for: compilation)
            Issue.record("Accepted a direct assignment to a read-only input of the emitted turn")
        } catch let error as SourceParseDiagnostic {
            #expect(error.message.contains("unexpected operation or write site"), "\(error)")
        }
    }

    @Test("The independent frame check detects a shared publisher that writes to the read-only input")
    func restrictedWriteSharedPublisher() throws {
        let name = "FieldIdentityCounter"
        let authored = try modelDeclaration(in: Source.counter, name: name)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let source = try expandedModel(Source.counter)
        let model = try modelDeclaration(in: source, name: name)
        try FieldIdentityProjection.validate(in: model, for: compilation)
        let state = try #require(model.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "State" })
        let count = try #require(compilation.program.layout.variables.first { $0.declaration.name == "count" }).id
        let tick = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "tick" }).id
        let plan = try #require(compilation.fieldIdentityPlans[tick])
        let markerName = try #require(plan.markers[count])
        let marker = try #require(state.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
            .first { $0.name.text == markerName })
        let target = try destination(in: marker)
        try #require(target.trimmedDescription == "state.count")
        let changed = replacing(target, with: "state.spare", in: source)

        let baseline = try runExternalGeneratedConsumer(files: [("Model.swift", Source.counter), ("Client.swift", Source.counterFrameClient)])
        try #require(baseline.status == 0, "\(baseline.output)")
        #expect(baseline.output.contains("counter frame preserved"))
        let observed = try runExternalGeneratedConsumer(files: [("Model.swift", changed), ("Client.swift", Source.counterFrameClient)])
        try #require(observed.status == 0, "\(observed.output)")
        #expect(observed.output.contains("counter frame changed: count=0 spare=1 previous=47 members=[0, 1] ready=false"),
                "\(observed.output)")
        let corrupted = try modelDeclaration(in: changed, name: name)
        do {
            try FieldIdentityProjection.validate(in: corrupted, for: compilation)
            Issue.record("Accepted a shared publisher that changed a read-only input")
        } catch let error as SourceParseDiagnostic {
            #expect(error.message.contains("destination must assign 'value' directly to 'state.count'"), "\(error)")
        }
    }

    @Test("The final send and visitor cannot publish the unchanged entry after the correct typed step")
    func staleSnapshotPublications() throws {
        let authored = try modelDeclaration(in: Source.model, name: Source.modelName)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let source = try expandedModel(Source.model)
        try FieldIdentityProjection.validate(in: modelDeclaration(in: source, name: Source.modelName), for: compilation)
        let ordinal = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "copyTwin" }).id.ordinal
        let paths = [
            ("_commitSelected", "_execution.state", "typed dispatch must publish"),
            ("_visitSuccessors\(ordinal)", "state.state", "typed visitor must publish")
        ]
        for (function, entry, diagnostic) in paths {
            let uses = try stepUses(named: function, in: source, modelName: Source.modelName)
            let operand = try #require(uses.snapshotPublications.first, "\(function)")
            let changed = replacing(operand, with: entry, in: source)
            let mutant = try modelDeclaration(in: changed, name: Source.modelName)
            do {
                try FieldIdentityProjection.validate(in: mutant, for: compilation)
                Issue.record("Accepted an unchanged State publication in \(function)")
            } catch let error as SourceParseDiagnostic {
                #expect(error.message.contains(diagnostic), "\(error)")
            }
        }
    }

    @Test("Scalar publication cannot relabel a field in an explicit Snapshot initializer")
    func scalarSnapshotInitializerMutation() throws {
        let authored = try modelDeclaration(in: Source.model, name: Source.modelName)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let source = try expandedModel(Source.model)
        let original = try modelDeclaration(in: source, name: Source.modelName)
        try FieldIdentityProjection.validate(in: original, for: compilation)
        let machine = try #require(original.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
        let snapshot = try #require(machine.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Snapshot" })
        try #require(!snapshot.memberBlock.members.contains { $0.decl.is(InitializerDeclSyntax.self) })
        let changed = replacing(snapshot.memberBlock.rightBrace, with: """
            fileprivate init(state: State) {
                var wrong = state
                wrong.result = state.first
                self.state = wrong
            }
            }
            """, in: source)
        let typeChecked = try compileExpansion(changed)
        try #require(typeChecked.status == 0, "\(typeChecked.output)")
        let mutant = try modelDeclaration(in: changed, name: Source.modelName)
        do {
            try FieldIdentityProjection.validate(in: mutant, for: compilation)
            Issue.record("Accepted a Snapshot initializer that replaces result with first")
        } catch let error as SourceParseDiagnostic {
            #expect(error.message.contains("typed dispatch requires direct stored Snapshot state"), "\(error)")
        }
    }

    @Test("The selected send and visitor cases cannot call another action's type-correct body")
    func actionRouterMutations() throws {
        let authored = try modelDeclaration(in: Source.model, name: Source.modelName)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let source = try expandedModel(Source.model)
        try FieldIdentityProjection.validate(in: modelDeclaration(in: source, name: Source.modelName), for: compilation)
        let selected = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "copyTwin" }).id.ordinal
        let alternate = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "failure" }).id.ordinal
        for (router, prefix, diagnostic) in [
            ("_commitSelected", "_step", "typed dispatch must publish the State returned by '_step\(selected)'"),
            ("_visitSuccessors", "_visitSuccessors", "typed visitor must forward the selected action to '_visitSuccessors\(selected)'")
        ] {
            let function = try machineMethod(named: router, in: source, modelName: Source.modelName)
            let statement = try #require(function.body?.statements.first)
            let expression = statement.item.as(ExprSyntax.self) ?? statement.item.as(ExpressionStmtSyntax.self)?.expression
            let selection = try #require(expression?.as(SwitchExprSyntax.self))
            let arm = try #require(selection.cases.compactMap { $0.as(SwitchCaseSyntax.self) }.first { branch in
                branch.label.as(SwitchCaseLabelSyntax.self)?.caseItems.first?.pattern
                    .as(ExpressionPatternSyntax.self)?.expression.trimmedDescription == ".copyTwin"
            })
            let sites = IdentityStepSites(viewMode: .sourceAccurate)
            sites.walk(arm)
            let calls = sites.selfCalls[prefix + String(selected), default: []]
            try #require(calls.count == 1)
            let member = try #require(calls[0].calledExpression.as(MemberAccessExprSyntax.self))
            let changed = replacing(member.declName.baseName, with: prefix + String(alternate), in: source)
            let typeChecked = try compileExpansion(changed)
            try #require(typeChecked.status == 0, "\(typeChecked.output)")
            let mutant = try modelDeclaration(in: changed, name: Source.modelName)
            do {
                try FieldIdentityProjection.validate(in: mutant, for: compilation)
                Issue.record("Accepted a .copyTwin branch routing into the failure action in \(router)")
            } catch let error as SourceParseDiagnostic {
                #expect(error.message.contains(diagnostic), "\(error)")
            }
        }
    }

    @Test("Public send must pass its action unchanged to checked dispatch")
    func publicSendRouteMutation() throws {
        let authored = try modelDeclaration(in: Source.model, name: Source.modelName)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let source = try expandedModel(Source.model)
        try FieldIdentityProjection.validate(in: modelDeclaration(in: source, name: Source.modelName), for: compilation)
        let sites = try stepUses(named: "send", in: source, modelName: Source.modelName)
        let calls = sites.localCalls["_commitSelected", default: []]
        try #require(calls.count == 1)
        let argument = try #require(calls[0].arguments.first?.expression)
        try #require(argument.trimmedDescription == "action")
        let changed = replacing(argument, with: ".copyTwin", in: source)
        let typeChecked = try compileExpansion(changed)
        try #require(typeChecked.status == 0, "\(typeChecked.output)")
        let mutant = try modelDeclaration(in: changed, name: Source.modelName)
        do {
            try FieldIdentityProjection.validate(in: mutant, for: compilation)
            Issue.record("Accepted public send forwarding a fixed action to typed dispatch")
        } catch let error as SourceParseDiagnostic {
            #expect(error.message.contains("public send must forward the original action to typed dispatch and fallback"), "\(error)")
        }
    }

    private func projection(in marker: EnumDeclSyntax) throws -> ExprSyntax {
        let method = try #require(marker.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_project" })
        return try #require(method.body?.statements.first?.item.as(ExprSyntax.self))
    }

    private func destination(in marker: EnumDeclSyntax) throws -> ExprSyntax {
        let method = try #require(marker.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_assign" })
        return try #require(method.body?.statements.first?.item.as(SequenceExprSyntax.self)?.elements.first)
    }

    @Test("Object emission rejects a different write, a stale entry read and a wrong terminal write")
    func executableTokenMutations() throws {
        let model = try CompiledModel(source: Source.model, declarationNamed: Source.modelName)
        let source = try expandedModel(Source.model)
        let ordinal = try #require(model.program.behavior.actions.first { $0.declaration.name == "copyTwin" }).id.ordinal
        let uses = try stepUses(named: "_step\(ordinal)", in: source, modelName: Source.modelName)
        let read = try #require(uses.operand(reading: "_write1", toProduce: "_write2"))
        let second = try #require(model.program.layout.variables.first { $0.declaration.name == "second" }).id.ordinal
        let staleEntry = "_entry\(second)"
        try #require(uses.initializers[staleEntry] != nil)
        let commit = try #require(uses.publishedOperand("_write2"))
        let baseline = try compileExpansion(source)
        try #require(baseline.status == 0, "\(baseline.output)")

        for (site, replacement, line) in [
            (read, "_write0", "let _write2"),
            (read, staleEntry, "let _write2"),
            (commit, "_write1", "_nativePublishField")
        ] {
            let mutant = replacing(site, with: replacement, in: source)
            let result = try compileExpansion(mutant)
            #expect(result.status != 0, "\(replacement)\n\(result.output)")
            #expect(result.output.contains("error:") && result.output.contains(line), "\(result.output)")
        }

        let advance = try #require(uses.calls["_nativeAdvanceFieldWrites"]?.first)
        var reused = Array(source.utf8)
        let after = advance.endPositionBeforeTrailingTrivia.utf8Offset
        reused.insert(contentsOf: "\n_ = \(advance.trimmedDescription)".utf8, at: after)
        let rejected = try compileExpansion(String(decoding: reused, as: UTF8.self))
        #expect(rejected.status != 0, "\(rejected.output)")
        #expect(rejected.output.contains("consumed more than once") || rejected.output.contains("used after consume"),
            "\(rejected.output)")
        #expect(rejected.output.contains("_nativeAdvanceFieldWrites"), "\(rejected.output)")
    }

    @Test("The three Set models keep authored outcomes under constrained Int and Bool extensions",
          arguments: [false, true])
    func externalCollectionClients(hostile: Bool) throws {
        let run = try runExternalGeneratedConsumer(files: [
            ("Counter.swift", Source.counter), ("Reordered.swift", Source.reordered), ("FlagSet.swift", Source.flagSet),
            ("Overloads.swift", hostile ? CompileAssumptionFixtures.overloads : ""), ("Client.swift", Source.collectionClient)
        ])
        try #require(run.status == 0, "\(run.output)")
        #expect(run.output.split(whereSeparator: \.isNewline).map(String.init) == [
            hostile ? "host [0, 11] false" : "host [0, 1] true",
            "Counter, Reordered and FlagSet matched their authored states"
        ])
    }

    @Test("The generated insertion, guard and overflowing arithmetic reject same-type operands with wrong origins")
    func operationTokenMutations() throws {
        let cases = [
            (Source.counter, "FieldIdentityCounter", "tick", "_nativeStageFieldMutation", "_write0", "spare"),
            (Source.reordered, "FieldIdentityReordered", "tick", "_nativeStageFieldMutation", "count", "spare"),
            (Source.flagSet, "FieldIdentityFlagSet", "tick", "_nativeStageFieldMutation", "ready", "decoy"),
            (Source.flagSet, "FieldIdentityFlagSet", "tick", "_nativeFieldPredicate", "ready", "decoy"),
            (Source.model, Source.modelName, "failure", "_nativeFieldAdd", "_write1", "_write0")
        ]
        for (authored, name, action, operation, originalField, substitutedField) in cases {
            let model = try CompiledModel(source: authored, declarationNamed: name)
            let ordinal = try #require(model.program.behavior.actions.first { $0.declaration.name == action }).id.ordinal
            let source = try expandedModel(authored)
            let uses = try stepUses(named: "_step\(ordinal)", in: source, modelName: name)
            let original = try token(originalField, in: model)
            let substitute = try token(substitutedField, in: model)
            try #require(uses.initializers[substitute] != nil)
            let site = try #require(uses.argument(in: operation, spelling: original), "\(name): \(operation) \(original)")
            let changed = replacing(site, with: substitute, in: source)
            let result = try compileExpansion(changed)
            #expect(result.status != 0, "\(name): \(operation)\n\(result.output)")
            #expect(result.output.contains("error:") && result.output.contains(operation), "\(result.output)")
        }
    }

    @Test("The emitter rejects an earlier IR assignment that would erase the first overflow")
    func wrongEarlierAssignment() throws {
        let authored = try modelDeclaration(in: Source.model, name: Source.modelName)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let id = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "failure" }).id
        let actual = compilation.program[id]
        let expectation = try #require(compilation.fieldIdentityPlans[id])
        let emitter = SwiftEmitter(model: compilation)
        _ = try emitter.fieldIdentityStep(actual, plan: expectation, name: "failure")
        var changes = 0
        let mutant = compilation.program.behavior.actions.checkingOperands { action in
            guard action.id == id else { return (action.bindings, action.body) }
            return action.traverse(mode: .rewrite, observe: { _, _ in }) { expression, _, _ in
                guard expression.operation == .value(.integer(Int.max)) else { return expression }
                changes += 1
                return .init(operation: .value(.integer(0)), resultType: .int, children: [])
            }
        }
        try #require(changes == 1)
        do {
            _ = try emitter.fieldIdentityStep(mutant[id.ordinal], plan: expectation, name: "failure")
            Issue.record("The emitter accepted an earlier write with a different value")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == "native.action.failure.fieldIdentity")
            #expect(diagnostic.actual.contains("authored operand"))
        }
    }

    @Test("Retagging an equal-typed guard operand still conflicts with the original predicate")
    func pairedGuardOperandMutation() throws {
        let modelName = "FieldIdentityFlagSet"
        let model = try CompiledModel(source: Source.flagSet, declarationNamed: modelName)
        let ordinal = try #require(model.program.behavior.actions.first { $0.declaration.name == "tick" }).id.ordinal
        let source = try expandedModel(Source.flagSet)
        let uses = try stepUses(named: "_step\(ordinal)", in: source, modelName: modelName)
        let predicate = try #require(uses.calls["_nativeFieldPredicate"]?.first)
        let arguments = Array(predicate.arguments)
        try #require(arguments.map { $0.label?.text } == [nil, "from", "at"])
        let ready = try token("ready", in: model)
        try #require(arguments[0].expression.trimmedDescription == ready)
        let alternate = try token("decoy", in: model)
        let finalReady = try #require(uses.initializers["_write1"]?.as(FunctionCallExprSyntax.self))
        try #require(finalReady.arguments.first?.expression.trimmedDescription == alternate)
        let alternateOrigin = try #require(finalReady.arguments.first { $0.label?.text == "from" }).expression
        let retagged = replacing(arguments[1].expression, with: alternateOrigin.trimmedDescription, in: source)
        let changed = replacing(arguments[0].expression, with: alternate, in: retagged)
        let result = try compileExpansion(changed)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error:") && result.output.contains("_nativeFieldPredicate"), "\(result.output)")
    }

    @Test("Retagging the wrong overflow operand still conflicts with the original operation")
    func pairedOverflowOperandMutation() throws {
        let model = try CompiledModel(source: Source.model, declarationNamed: Source.modelName)
        let ordinal = try #require(model.program.behavior.actions.first { $0.declaration.name == "failure" }).id.ordinal
        let source = try expandedModel(Source.model)
        let uses = try stepUses(named: "_step\(ordinal)", in: source, modelName: Source.modelName)
        let addition = try #require(uses.calls["_nativeFieldAdd"]?.first)
        let arguments = Array(addition.arguments)
        try #require(arguments.count >= 4 && arguments[0].expression.trimmedDescription == "_write1")
        try #require(arguments[1].label?.text == "from")
        let unread = try #require(uses.publication("_write0"))
        let unreadOrigin = try #require(unread.arguments.first { $0.label?.text == "at" }).expression
        let retagged = replacing(arguments[1].expression, with: unreadOrigin.trimmedDescription, in: source)
        let changed = replacing(arguments[0].expression, with: "_write0", in: retagged)
        let result = try compileExpansion(changed)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("error:") && result.output.contains("_nativeFieldAdd"), "\(result.output)")
    }

    func token(_ field: String, in model: CompiledModel) throws -> String {
        if field.hasPrefix("_write") { return field }
        let variable = try #require(model.program.layout.variables.first { $0.declaration.name == field })
        return "_entry\(variable.id.ordinal)"
    }

    @Test("An external client cannot rewrap a raw value as an authored entry token")
    func cannotMintEntryToken() throws {
        let client = #"""
            import SwiftTLA

            @main struct Client {
                static func main() {
                    typealias Origin = SwiftTLA._NativeEntry<ExecutableTwins.State._SwiftTLAField0>
                    _ = SwiftTLA._NativeFieldValue<Origin>(8)
                }
            }
            """#
        let result = try runExternalGeneratedConsumer(files: [("Model.swift", Source.model), ("Client.swift", client)],
                                                      run: false)
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("initializer is inaccessible") && result.output.contains("_NativeFieldValue<Origin>(8)"),
            "\(result.output)")
    }

    func stepUses(named name: String, in source: String, modelName: String, parameterCount: Int? = nil) throws -> IdentityStepSites {
        let method = try machineMethod(named: name, in: source, modelName: modelName, parameterCount: parameterCount)
        let uses = IdentityStepSites(viewMode: .sourceAccurate)
        uses.walk(method)
        return uses
    }

    private func machineMethod(
        named name: String, in source: String, modelName: String, parameterCount: Int? = nil
    ) throws -> FunctionDeclSyntax {
        let owner = try modelDeclaration(in: source, name: modelName)
        let machine = try #require(owner.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
        return try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == name && (parameterCount == nil || $0.signature.parameterClause.parameters.count == parameterCount) })
    }

    private func modelDeclaration(in text: String, name: String) throws -> StructDeclSyntax {
        try #require(Parser.parse(source: text).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == name })
    }

    func expandedModel(_ text: String) throws -> String {
        let file = Parser.parse(source: text)
        let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_", sourceFiles: [
            file: .init(moduleName: "GeneratedConsumer", fullFilePath: "Model.swift")
        ])
        let source = try MacroExpansionHost.expandEngineModel(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return source
    }

    func compileExpansion(_ source: String) throws -> (status: Int32, output: String) {
        try runExternalGeneratedConsumer(files: [
            ("Model.swift", source), ("Client.swift", "@main struct Client { static func main() {} }")
        ], run: false)
    }

    func replacing(_ expression: some SyntaxProtocol, with replacement: String, in source: String) -> String {
        var bytes = Array(source.utf8)
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        bytes.replaceSubrange(start..<end, with: replacement.utf8)
        return String(decoding: bytes, as: UTF8.self)
    }

    @Test("TLC follows the fixed authored binder and distinguishes the same-type substitution when values differ",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTwinIdentity() throws {
        let model = try CompiledModel(source: Source.model, declarationNamed: Source.modelName)
        let rendered = try model.render()
        let root = rendered.tlaBundle.root.tla
        let wrongWriter = try replaceFormalWriter(in: root, rendered: rendered)

        let original = try runProbe(model: model, rendered: rendered, root: root, initialSeconds: [0, 8],
            id: "field-identity-twins")
        try #require(original.outcome == .completed, "\(original.output)")
        print("Semantic probe · field-identity-twins · TLC=two starts, two labeled copies and first overflow")

        let equal = try runProbe(model: model, rendered: rendered, root: wrongWriter, initialSeconds: [0],
            id: "field-identity-equal-wrong-writer")
        try #require(equal.outcome == .completed, "\(equal.output)")
        print("Semantic probe · field-identity-equal-wrong-writer · TLC=equal values conceal the wrong writer")

        let different = try runProbe(model: model, rendered: rendered, root: wrongWriter, initialSeconds: [8],
            id: "field-identity-distinct-wrong-writer")
        try #require(different.outcome == .safetyViolation, "\(different.output)")
        try #require(different.output.contains("Invariant ExpectedTwins is violated"), "\(different.output)")
        print("Semantic probe · field-identity-distinct-wrong-writer · TLC=safetyViolation")
    }

    @Test("Pinned TLC observes the authored collection member and each complete result",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredCollectionIdentity() throws {
        for fixture in CollectionFixture.allCases {
            let rendered = try CompiledModel(source: fixture.source, declarationNamed: fixture.modelName).render()
            let bundle = rendered.tlaBundle
            let hostile = try CompiledModel(source: fixture.source + "\n\n" + CompileAssumptionFixtures.overloads,
                declarationNamed: fixture.modelName).render().tlaBundle
            #expect(bundle.root == hostile.root && bundle.imports == hostile.imports && bundle.cfg == hostile.cfg)

            func number(_ integer: Int) -> String {
                bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(integer) : String(integer)
            }

            let tick = try action("tick", in: rendered).emittedInvocationName
            let name = "FieldIdentityCollectionProbe"
            let probe = #"""
                ---- MODULE \#(name) ----
                EXTENDS \#(bundle.root.name), TLC
                VARIABLE sent
                ProbeInit == Init /\ sent = FALSE
                ProbeNext == ~sent /\ \#(tick) /\ sent' = TRUE
                ExpectedInsertion ==
                    /\ ready = (~sent)
                    /\ (IF sent THEN \#(fixture.fields(sent: true, number: number))
                                 ELSE \#(fixture.fields(sent: false, number: number)))
                ExpectedStates == TLCGet("stats").distinct = 2
                ====
                """#
            let cfg = """
                INIT ProbeInit
                NEXT ProbeNext
                CHECK_DEADLOCK FALSE
                INVARIANT ExpectedInsertion
                POSTCONDITION ExpectedStates
                """
            let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: name, probe: probe, cfg: cfg, id: fixture.id)
            try #require(result.outcome == .completed, "\(result.output)")
            print("Semantic probe · \(fixture.id) · TLC=one start and one labeled insertion")
            if case .counter = fixture {
                let body = try formalActionBody(tick, in: bundle.root.tla)
                let unchanged = body.matches(of: #/\bUNCHANGED spare\b/#)
                try #require(unchanged.count == 1)
                var corrupted = bundle.root.tla
                corrupted.replaceSubrange(unchanged[0].range, with: "spare' = \(number(1))")
                let rejected = try runProbe(bundle: bundle, root: corrupted, name: name, probe: probe, cfg: cfg,
                                            id: "field-identity-read-only-write")
                try #require(rejected.outcome == .safetyViolation, "\(rejected.output)")
                #expect(rejected.output.contains("Invariant ExpectedInsertion is violated"), "\(rejected.output)")
                print("Semantic probe · field-identity-read-only-write · TLC=changing the preserved input violates the authored frame")
            }
        }
    }

    private enum CollectionFixture: String, CaseIterable {
        case counter, reordered, flagSet = "flag-set"

        var id: String { "field-identity-\(rawValue)" }

        var modelName: String {
            switch self {
            case .counter: "FieldIdentityCounter"
            case .reordered: "FieldIdentityReordered"
            case .flagSet: "FieldIdentityFlagSet"
            }
        }

        var source: String {
            switch self {
            case .counter: Source.counter
            case .reordered: Source.reordered
            case .flagSet: Source.flagSet
            }
        }

        func fields(sent: Bool, number: (Int) -> String) -> String {
            switch self {
            case .counter:
                let members = sent ? "{\(number(0)), \(number(1))}" : "{\(number(0))}"
                return #"count = \#(number(sent ? 1 : 0)) /\ spare = \#(number(47)) /\ previous = \#(number(sent ? 47 : 0)) /\ seen = \#(members)"#
            case .reordered:
                return #"count = \#(number(sent ? 2 : 0)) /\ spare = \#(number(2)) /\ seen = {\#(number(0))}"#
            case .flagSet:
                return #"~decoy /\ flags = \#(sent ? "{FALSE, TRUE}" : "{FALSE}")"#
            }
        }
    }

    func action(_ name: String, in rendered: RenderedSpecification) throws -> RenderedAction {
        try #require(rendered.actions.first { $0.sourceName == name && $0.arguments.isEmpty })
    }

    private func formalActionBody(_ name: String, in source: String) throws -> Substring {
        let header = try #require(source.range(of: "\n\(name) =="))
        let afterHeader = source[header.upperBound...]
        let declarationBoundary = #/\n(?:LOCAL )?[A-Za-z_][A-Za-z_0-9]*(?:\([^\r\n]*\))? ==/#
        let end = afterHeader.firstMatch(of: declarationBoundary)?.range.lowerBound ?? source.endIndex
        return source[header.upperBound..<end]
    }

    private func replaceFormalWriter(in source: String, rendered: RenderedSpecification) throws -> String {
        let action = try action("copyTwin", in: rendered)
        let body = try formalActionBody(action.emittedBaseName, in: source)

        func writtenBinding(_ field: String) throws -> Substring {
            let assignment = try Regex(#"\b"# + field + #"'\s*=\s*(__atomic_[A-Za-z_0-9]+)\b"#)
            let match = try #require(body.firstMatch(of: assignment))
            return try #require(match.output[1].substring)
        }

        let first = try writtenBinding("first")
        let second = try writtenBinding("second")
        let result = try writtenBinding("result")
        try #require(Set([first, second, result]).count == 3)
        let reads = #/\bLET\s+(__atomic_[A-Za-z_0-9]+)\s*==\s*(__atomic_[A-Za-z_0-9]+)\s+IN\b/#
        let operand = try #require(body.matches(of: reads).first { $0.1 == result }).2
        try #require(operand == second)
        var changed = source
        changed.replaceSubrange(operand.startIndex..<operand.endIndex, with: first)
        return changed
    }

    private func runProbe(
        model: CompiledModel, rendered: RenderedSpecification, root: String, initialSeconds: [Int], id: String
    ) throws -> (outcome: TLCExecutionOutcome, output: String) {
        let bundle = rendered.tlaBundle
        let copy = try action("copyTwin", in: rendered).emittedInvocationName
        let failure = try action("failure", in: rendered).emittedInvocationName
        let ordinal = try #require(model.program.behavior.actions.first { $0.declaration.name == "failure" }).id.ordinal
        let name = "ExecutableTwinsProbe"

        func number(_ integer: Int) -> String {
            bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(integer) : String(integer)
        }

        let allowedSeconds = initialSeconds.map(number).joined(separator: ", ")
        let arrivals = initialSeconds.map { value in
            "startSecond = \(number(value)) /\\ second = \(number(value + 1)) /\\ result = \(number(value + 1))"
        }.map { "(\($0))" }.joined(separator: " \\/ ")
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            VARIABLES sent, startSecond
            ProbeInit == Init /\ sent = FALSE /\ startSecond = second /\ second \in {\#(allowedSeconds)}
            ProbeNext == ~sent /\ \#(copy) /\ sent' = TRUE /\ UNCHANGED startSecond
            ExpectedTwins ==
                /\ unread = \#(number(17))
                /\ ~decoy
                /\ ready = (~sent)
                /\ IF sent THEN first = \#(number(1)) /\ (\#(arrivals))
                      ELSE first = \#(number(0)) /\ result = \#(number(0)) /\ second = startSecond
            ExpectedOverflow ==
                /\ ~ENABLED \#(failure)
                /\ __SwiftTLAOverflowFailure\#(ordinal) = ready
                /\ (ready => /\ __SwiftTLAOverflowOperands\#(ordinal) = <<\#(number(Int.max)), \#(number(1))>>
                              /\ __SwiftTLAOverflowBefore\#(ordinal) = <<\#(number(19)), \#(number(Int.max))>>)
            ExpectedTotal == TLCGet("stats").distinct = \#(initialSeconds.count * 2)
            ====
            """#
        let cfg = """
            INIT ProbeInit
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedTwins
            INVARIANT ExpectedOverflow
            POSTCONDITION ExpectedTotal
            """
        return try runProbe(bundle: bundle, root: root, name: name, probe: probe, cfg: cfg, id: id)
    }

    func runProbe(
        bundle: TLAModuleBundle, root: String, name: String, probe: String, cfg: String, id: String
    ) throws -> (outcome: TLCExecutionOutcome, output: String) {
        guard case .compiled(_, _, let dependencies) = bundle.provenance else {
            throw ProbeError.missingCompilerDependencies
        }
        let modules = bundle.files.map { ($0.name, $0.name == bundle.root.name ? root : $0.tla) }
        return try pinnedTLCRun(modules: modules + [(name, probe)], root: name, cfg: cfg, id: id,
            dependencies: dependencies + [.init(importingModule: name, importedModule: bundle.root.name, structuralPath: [])])
    }

    private enum ProbeError: Error { case missingCompilerDependencies }
}


final class IdentityStepSites: SyntaxVisitor {
    var initializers: [String: ExprSyntax] = [:]
    var snapshotPublications: [ExprSyntax] = []
    var calls: [String: [FunctionCallExprSyntax]] = [:]
    var selfCalls: [String: [FunctionCallExprSyntax]] = [:]
    var localCalls: [String: [FunctionCallExprSyntax]] = [:]

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        if let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
           let value = node.initializer?.value {
            initializers[name] = value
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
            if member.base?.trimmedDescription == "SwiftTLA" {
                calls[member.declName.baseName.text, default: []].append(node)
            } else if member.base?.trimmedDescription == "Self" {
                selfCalls[member.declName.baseName.text, default: []].append(node)
            }
        } else if let local = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            localCalls[local.baseName.text, default: []].append(node)
        }
        if node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Snapshot",
           node.arguments.count == 1, let argument = node.arguments.first, argument.label?.text == "state",
           argument.expression.trimmedDescription == "_typedState" {
            snapshotPublications.append(argument.expression)
        }
        return .visitChildren
    }

    func operand(reading source: String, toProduce destination: String) -> ExprSyntax? {
        initializers[destination]?.as(FunctionCallExprSyntax.self)?.arguments
            .first { $0.expression.trimmedDescription == source }?.expression
    }

    func argument(in operation: String, spelling: String) -> ExprSyntax? {
        calls[operation]?.flatMap { $0.arguments.map(\.expression) }.first { $0.trimmedDescription == spelling }
    }

    func publication(_ name: String) -> FunctionCallExprSyntax? {
        calls["_nativePublishField"]?.first { $0.arguments.first?.expression.trimmedDescription == name }
    }

    func publishedOperand(_ name: String) -> ExprSyntax? {
        publication(name)?.arguments.first?.expression
    }
}
