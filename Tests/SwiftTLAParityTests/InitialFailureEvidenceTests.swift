import Foundation
import Testing
import SwiftTLA
import SwiftSyntax
import SwiftParser
import SwiftBasicFormat
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
@testable import UpstreamParity

@Suite("Selected initial failure evidence")
struct InitialFailureEvidenceTests {
    @Test("A failure-only initializer retains native and actual TLA output for a proof without a graph")
    func preparesSelectedFailureProof() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swifttla-initial-failure-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let sha = String(repeating: "a", count: 40)
        let authoredModel = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/UpstreamParity/ValidationModels/CheckedAdditionPrefixInitialModel.swift")
        let authoredSource = try Data(contentsOf: authoredModel)
        func emitNative(_ source: Data) throws -> String {
            let model = try CompiledModel(source: String(decoding: source, as: UTF8.self),
                declarationNamed: "CheckedAdditionPrefixInitialModel")
            let members = try model.nativeMembers()
            let text = members.map { $0.formatted().description }.joined(separator: "\n")
            let parsed = Parser.parse(source: text)
            guard !parsed.hasError else { throw InitialFailureEvidenceError.unsupportedGeneratedOutput }
            let input = members.flatMap { $0.tokens(viewMode: .sourceAccurate).map(\.text) }
            let output = parsed.tokens(viewMode: .sourceAccurate).map(\.text).filter { !$0.isEmpty }
            guard input.elementsEqual(output, by: { $0.utf8.elementsEqual($1.utf8) }) else {
                throw InitialFailureEvidenceError.unsupportedGeneratedOutput
            }
            return text
        }
        let nativeSource = try emitNative(authoredSource)
        let report = try InitialFailureEvidence.prepare(sourceSHA: sha, authoredSource: authoredSource,
            nativeSource: nativeSource, to: directory)
        for name in ["SwiftTLACopyActionProof.tla", "SwiftTLACopyAuthored.tla", "SwiftTLAInitialFailureProof.tla",
                     "CheckedAdditionPrefixInitialModel.tla", "CheckedAdditionPrefixInitialModel.cfg"] {
            let bytes = try Data(contentsOf: directory.appendingPathComponent("generated-tla")
                .appendingPathComponent(name))
            Attachment.record(Array(bytes), named: name)
        }
        Attachment.record(Array(authoredSource), named: "DirectCopyAuthoredModel.swift")
        let changedRHS = String(decoding: authoredSource, as: UTF8.self)
            .replacingOccurrences(of: "State.initial(\\.first) + 2", with: "State.initial(\\.first) + 7")
        try #require(Data(changedRHS.utf8) != authoredSource)
        let changedNative = try emitNative(Data(changedRHS.utf8))
        try #require(changedNative != nativeSource)
        do {
            _ = try InitialFailureEvidence.prepare(sourceSHA: sha, authoredSource: authoredSource,
                nativeSource: changedNative, to: directory.appendingPathComponent("changed-rhs"))
            Issue.record("A changed initializer RHS was accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native._initialStates.completeIntOutput")
        }
        let instanceBytes = try Data(contentsOf: directory.appendingPathComponent("instance-native-initial-source.swift"))
        let comparisonBytes = try Data(contentsOf: directory.appendingPathComponent("instance-native-initial-comparison.json"))
        #expect(report.instanceNativeSourceSHA256 == SHA256.hex(instanceBytes))
        #expect(report.instanceNativeComparisonSHA256 == SHA256.hex(comparisonBytes))
        try checkCopyReadEvidence(sourceSHA: sha, directory: directory, authoredSource: authoredSource,
            nativeSource: nativeSource, emitNative: emitNative)
        #expect(report.schema == "swifttla.initial-failure-proof-v15")
        #expect(report.result == "prepared")
        #expect(report.sourceSHA == sha)
        #expect(!report.graphCompared)
        #expect(report.site == 2)
        #expect(report.kind == "integerOverflow.addition")
        #expect(report.operands == [3, Int.max])

        let native = try Data(contentsOf: directory.appendingPathComponent("native-initial-failure.json"))
        struct NativeFailures: Decodable {
            struct Failure: Decodable {
                struct Binding: Decodable {
                    let name: String
                    let value: TLAValue
                }
                let site: Int
                let kind: String
                let operands: [Int]
                let before: [Binding]
            }
            let failures: [Failure]
        }
        let failures = try JSONDecoder().decode(NativeFailures.self, from: native).failures
        #expect(failures.count == 1)
        let failure = try #require(failures.first)
        #expect(failure.site == 2)
        #expect(failure.kind == "integerOverflow.addition")
        #expect(failure.operands == [3, Int.max])
        #expect(failure.before.map(\.name) == ["first", "second"])
        #expect(failure.before.count == 2)
        #expect(failure.before.first { $0.name == "first" }?.value == .int(1))
        #expect(failure.before.first { $0.name == "second" }?.value == .int(3))
        let generated = directory.appendingPathComponent("generated-tla")
        let module = try Data(contentsOf: generated.appendingPathComponent("\(report.module).tla"))
        let checkModule = try Data(contentsOf: generated.appendingPathComponent("\(report.checkModule).tla"))
        let checkConfiguration = try Data(contentsOf: generated.appendingPathComponent("\(report.checkModule).cfg"))
        let proof = try Data(contentsOf: generated.appendingPathComponent("SwiftTLAInitialFailureProof.tla"))
        #expect(report.nativeSHA256 == SHA256.hex(native))
        #expect(try Data(contentsOf: directory.appendingPathComponent("authored-model.swift")) == authoredSource)
        #expect(report.authoredSourceSHA256 == SHA256.hex(authoredSource))
        #expect(report.moduleSHA256 == SHA256.hex(module))
        #expect(report.checkModuleSHA256 == SHA256.hex(checkModule))
        #expect(report.checkConfigurationSHA256 == SHA256.hex(checkConfiguration))
        #expect(report.proofSHA256 == SHA256.hex(proof))
        #expect(try JSONDecoder().decode(InitialFailureEvidenceReport.self,
            from: Data(contentsOf: directory.appendingPathComponent("preparation.json"))).result == "prepared")
        let proofText = try String(contentsOf: generated.appendingPathComponent("SwiftTLAInitialFailureProof.tla"),
            encoding: .utf8)
        #expect(proofText.contains("InitialFailurePrecedesGraph"))
        #expect(proofText.contains("1073741824"))
        #expect(proofText.contains("ExpectedBefore == <<[name |-> \"first\", value |-> 1], [name |-> \"second\", value |-> 3]>>"))
        #expect(proofText.contains("before |-> ExpectedBefore"))
        #expect(proofText.contains("ExpectedFailures == {ExpectedFailure}"))
        #expect(proofText.contains("THEOREM CompleteFailureEvents =="))
        #expect(proofText.contains("__SwiftTLAInitialFailureEvents = ExpectedFailures"))
        let plans = "<<" + [
            "<<\"first\", [count |-> 1, kinds |-> <<\"literal\">>, literals |-> <<1>>, reads |-> <<\"first\">>, left |-> <<0>>, right |-> <<0>>]>>",
            "<<\"second\", [count |-> 3, kinds |-> <<\"read\", \"literal\", \"add\">>, literals |-> <<0, 2, 0>>, reads |-> <<\"first\", \"second\", \"second\">>, left |-> <<0, 0, 1>>, right |-> <<0, 0, 2>>]>>",
            "<<\"last\", [count |-> 3, kinds |-> <<\"read\", \"literal\", \"add\">>, literals |-> <<0, ((7 * 1073741824 + 1073741823) * 1073741824 + 1073741823), 0>>, reads |-> <<\"second\", \"last\", \"last\">>, left |-> <<0, 0, 1>>, right |-> <<0, 0, 2>>]>>",
        ].joined(separator: ", ") + ">>"
        #expect(proofText.contains("SourceInitializers == \(plans)\n"))
        #expect(proofText.contains("LoweredInitializers == \(plans)\n"))
        #expect(proofText.contains("NativeInitializers == \(plans)\n"))
        #expect(report.nativeInitializersSHA256 == SHA256.hex(Data(plans.utf8)))
        #expect(report.nativeSourceSHA256 == SHA256.hex(Data(nativeSource.utf8)))
        #expect(try String(contentsOf: directory.appendingPathComponent("native-initial-source.swift"),
            encoding: .utf8) == nativeSource)
        let compilerReads = "{\"first\", \"last\", \"second\"}"
        let compilerInputs = "<<" + [
            "[root |-> <<\"literal\", 1>>, reads |-> \(compilerReads)]",
            "[root |-> <<\"add\", <<\"read\", \"first\">>, <<\"literal\", 2>>>>, reads |-> \(compilerReads)]",
            "[root |-> <<\"add\", <<\"read\", \"second\">>, <<\"literal\", ((7 * 1073741824 + 1073741823) * 1073741824 + 1073741823)>>>>, reads |-> \(compilerReads)]",
        ].joined(separator: ", ") + ">>"
        #expect(proofText.contains("SourceCompilerInputs == \(compilerInputs)\n"))
        let sourceViews = "<<" + [
            "<<\"first\", [root |-> 1, kinds |-> <<\"literal\">>, literals |-> <<1>>, reads |-> <<0>>, left |-> <<0>>, right |-> <<0>>]>>",
            "<<\"second\", [root |-> 1, kinds |-> <<\"add\", \"read\", \"literal\">>, literals |-> <<0, 0, 2>>, reads |-> <<0, \"first\", 0>>, left |-> <<2, 0, 0>>, right |-> <<3, 0, 0>>]>>",
            "<<\"last\", [root |-> 1, kinds |-> <<\"add\", \"read\", \"literal\">>, literals |-> <<0, 0, ((7 * 1073741824 + 1073741823) * 1073741824 + 1073741823)>>, reads |-> <<0, \"second\", 0>>, left |-> <<2, 0, 0>>, right |-> <<3, 0, 0>>]>>",
        ].joined(separator: ", ") + ">>"
        #expect(proofText.contains("SourceSyntaxViews == \(sourceViews)\n"))
        #expect(proofText.contains("SourceSyntaxOrigins == <<<<1>>, <<2, 3, 1>>, <<2, 3, 1>>>>\n"))
        #expect(proofText.contains("SourceSyntaxIndices == <<<<1>>, <<3, 1, 2>>, <<3, 1, 2>>>>\n"))
        #expect(report.sourceInitializersSHA256 == SHA256.hex(Data(plans.utf8)))
        #expect(report.loweredInitializersSHA256 == SHA256.hex(Data(plans.utf8)))
        #expect(report.sourceCompilationIdentity == (try syntaxSpecification(CheckedAdditionPrefixInitialModel.self, in: "../../Sources/UpstreamParity/ValidationModels/CheckedAdditionPrefixInitialModel.swift")).identity.description)
        #expect(proofText.contains("THEOREM SourceInitializersMatchLoweredIR =="))
        #expect(proofText.contains("THEOREM InitializerPlansInvokeCheckedExpressionParent =="))
        #expect(proofText.contains("ProofInitialization!Expressions!LiteralReadAddCertificateSuppliesExpressionParent"))
        let layout = "<<" + [
            "[declaration |-> \"first\", name |-> \"first\", ordinal |-> 0, origin |-> \"source\"]",
            "[declaration |-> \"second\", name |-> \"second\", ordinal |-> 1, origin |-> \"source\"]",
            "[declaration |-> \"last\", name |-> \"last\", ordinal |-> 2, origin |-> \"source\"]",
            "[declaration |-> \"pc\", name |-> \"pc\", ordinal |-> 3, origin |-> \"programCounter\"]",
        ].joined(separator: ", ") + ">>"
        let order = "<<0, 1, 2, 3>>"
        let prefixes = "<<<<>>, <<0>>, <<0, 1>>, <<0, 2, 1>>>>"
        #expect(proofText.contains("ActualLayout == \(layout)\n"))
        #expect(proofText.contains("ActualInitializationOrder == \(order)\n"))
        #expect(proofText.contains("ActualPrefixOrders == \(prefixes)\n"))
        #expect(report.layoutSHA256 == SHA256.hex(Data(layout.utf8)))
        #expect(report.initializationOrderSHA256 == SHA256.hex(Data(order.utf8)))
        #expect(proofText.contains("NativeInitializationOrder == \(order)\n"))
        #expect(report.nativeInitializationOrderSHA256 == SHA256.hex(Data(order.utf8)))
        #expect(report.prefixOrdersSHA256 == SHA256.hex(Data(prefixes.utf8)))
        #expect(proofText.contains("NativePrefixOrders == \(prefixes)\n"))
        #expect(report.nativePrefixOrdersSHA256 == SHA256.hex(Data(prefixes.utf8)))
        #expect(proofText.contains("THEOREM ActualPrefixRecordsInvokeInitializationDecoder =="))
        #expect(proofText.contains("ProofInitialization!RenderedInitialPrefixAndSiteDecodingRetainsEveryIdentity"))
        let seeds = "<<[ordinal |-> 3, value |-> \"stay\"]>>"
        #expect(proofText.contains("ActualControlSeeds == \(seeds)\n"))
        let preparation = try #require(JSONSerialization.jsonObject(with:
            Data(contentsOf: directory.appendingPathComponent("preparation.json"))) as? [String: Any])
        #expect(preparation["controlSeedsSHA256"] as? String == SHA256.hex(Data(seeds.utf8)))
        let nativeSeedHash = try #require(preparation["nativeControlSeedsSHA256"] as? String)
        #expect(nativeSeedHash == SHA256.hex(Data(seeds.utf8)))
        #expect(proofText.contains("NativeControlSeeds == \(seeds)\n"))
        #expect(proofText.contains("ProofInitialization!InitializationHistoriesNeedOnlyReachableChildAgreement"))
        #expect(proofText.contains("ProofInitialization!DeterministicReachableInitializersConstructTheirOrderedObservations"))
        let helper = "SwiftTLA._nativeIntAdd(_arithmetic0, _arithmetic1)"
        try #require(nativeSource.components(separatedBy: helper).count == 3)
        let rebound = nativeSource.replacingOccurrences(of: helper,
            with: "SwiftTLA._NativeMachineOperations.add(_arithmetic0, _arithmetic1)")
        try #require(rebound != nativeSource)
        #expect(throws: CompilationDiagnostic.self) {
            try InitialFailureEvidence.prepare(sourceSHA: sha, authoredSource: authoredSource,
                nativeSource: rebound, to: directory.appendingPathComponent("rejected"))
        }
        let retainedFailures = "SwiftTLA._nativeInitialOutcomes(states: result, failures: failures)"
        try #require(nativeSource.components(separatedBy: retainedFailures).count == 2)
        let droppedFailures = nativeSource.replacingOccurrences(of: retainedFailures,
            with: "SwiftTLA._nativeInitialOutcomes(states: result, failures: [])")
        try #require(droppedFailures != nativeSource)
        do {
            _ = try InitialFailureEvidence.prepare(sourceSHA: sha, authoredSource: authoredSource,
                nativeSource: droppedFailures, to: directory.appendingPathComponent("dropped-failures"))
            Issue.record("The native source erased failures but its proof input was accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native._initialStates.completeIntOutput")
        }
        let retainedOutcomes = "SwiftTLA._mapNativeInitialOutcomes(outcome)"
        try #require(nativeSource.components(separatedBy: retainedOutcomes).count == 2)
        let erasedOutcomes = nativeSource.replacingOccurrences(of: retainedOutcomes,
            with: "SwiftTLA._mapNativeInitialOutcomes(SwiftTLA.InitialEvaluationOutcomes<Snapshot>(states: [], failures: []))")
        try #require(erasedOutcomes != nativeSource)
        do {
            _ = try InitialFailureEvidence.prepare(sourceSHA: sha, authoredSource: authoredSource,
                nativeSource: erasedOutcomes, to: directory.appendingPathComponent("erased-public-outcomes"))
            Issue.record("The public native outcome adapter erased failures but its proof input was accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.initialConstruction")
        }
        let firstToken = "SwiftTLA._nativeFormalProjectionToken(validating: \"first\")!"
        let secondToken = "SwiftTLA._nativeFormalProjectionToken(validating: \"second\")!"
        let machine = try #require(Parser.parse(source: nativeSource).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "Machine" })
        let projectionTokens = try #require(machine.memberBlock.members.compactMap {
            $0.decl.as(VariableDeclSyntax.self)
        }.first { $0.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
            == "__swifttlaFormalProjectionTokens" }).trimmedDescription
        try #require(nativeSource.components(separatedBy: projectionTokens).count == 2)
        try #require(projectionTokens.components(separatedBy: firstToken).count == 2)
        try #require(projectionTokens.components(separatedBy: secondToken).count == 2)
        let swappedTable = projectionTokens.replacingOccurrences(of: firstToken, with: "__swappedToken__")
            .replacingOccurrences(of: secondToken, with: firstToken)
            .replacingOccurrences(of: "__swappedToken__", with: secondToken)
        let swappedTokens = nativeSource.replacingOccurrences(of: projectionTokens, with: swappedTable)
        try #require(swappedTokens != nativeSource)
        do {
            _ = try InitialFailureEvidence.prepare(sourceSHA: sha, authoredSource: authoredSource,
                nativeSource: swappedTokens, to: directory.appendingPathComponent("swapped-tokens"))
            Issue.record("A permuted formal token table was accepted as initialization proof input")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.formalProjection")
        }
        for (index, change) in [
            ("evaluatingInitializerOrdinal = 2", "evaluatingInitializerOrdinal = 1",
             1, "native._initialStates.completeIntOutput"),
            ("evaluatingInitialBindings = { [_value_first_0, _value_second_1] in",
             "evaluatingInitialBindings = { [_value_second_1] in",
             1, "native._initialStates.completeIntOutput"),
            (firstToken, "SwiftTLA.TLAStateProjection.Token(validating: \"first\")!",
             1, "native.formalProjection"),
            ("SwiftTLA._nativeFormalInt(snapshot.state.first)", "SwiftTLA._nativeFormalInt(snapshot.state.second)",
             1, "native.formalProjection"),
            ("SwiftTLA._nativeFormalInt(snapshot.state.second)", "SwiftTLA._nativeFormalInt(0)",
             1, "native.formalProjection"),
            ("SwiftTLA._nativeFormalString(\"stay\")", "SwiftTLA._nativeFormalString(\"changed\")",
             1, "native.formalProjection"),
            ("SwiftTLA._nativeFormalString(\"stay\")", ".string(\"stay\")",
             1, "native.formalProjection"),
            ("let _value_pc_3: _ControlLocation = _ControlLocation.location0",
             "let _value_pc_3: _ControlLocation = _ControlLocation.location1",
             1, "native._initialStates.completeIntOutput"),
        ].enumerated() {
            let (original, replacement, occurrences, path) = change
            let target = original == firstToken ? projectionTokens : nativeSource
            try #require(target.components(separatedBy: original).count == occurrences + 1, Comment(rawValue: original))
            let changedTarget = target.replacingOccurrences(of: original, with: replacement)
            let changedProjection = original == firstToken
                ? nativeSource.replacingOccurrences(of: projectionTokens, with: changedTarget)
                : changedTarget
            try #require(changedProjection != nativeSource)
            do {
                _ = try InitialFailureEvidence.prepare(sourceSHA: sha, authoredSource: authoredSource,
                    nativeSource: changedProjection, to: directory.appendingPathComponent("changed-projection-\(index)"))
                Issue.record("A changed projection or prefix was accepted as initialization proof input: \(index)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == path)
            }
        }
        #expect(proofText.contains("THEOREM CompleteInitializationMatchesActualOutputs =="))
        #expect(proofText.contains("ResolvedInitializers == \(plans)\n"))
        #expect(preparation["resolvedInitializersSHA256"] as? String == SHA256.hex(Data(plans.utf8)))
        let resolvedTypes = "<<" + [
            "[ordinal |-> 0, type |-> \"Int\"]",
            "[ordinal |-> 1, type |-> \"Int\"]",
            "[ordinal |-> 2, type |-> \"Int\"]",
            "[ordinal |-> 3, type |-> \"_ControlLocation\"]",
        ].joined(separator: ", ") + ">>"
        #expect(proofText.contains("ResolvedVariableTypes == \(resolvedTypes)\n"))
        #expect(preparation["resolvedVariableTypesSHA256"] as? String == SHA256.hex(Data(resolvedTypes.utf8)))
        #expect(proofText.contains("THEOREM LoweredInitializersMatchResolvedIR =="))
        let sourceControl = "\"stay\""
        #expect(proofText.contains("SourceInitialControl == \(sourceControl)\n"))
        #expect(preparation["sourceInitialControlSHA256"] as? String == SHA256.hex(Data(sourceControl.utf8)))
        #expect(proofText.contains("THEOREM SourceInitialControlMatchesResolvedIR =="))
    }

    @Test("Invalid source provenance is refused before output")
    func rejectsInvalidRevision() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swifttla-invalid-revision-\(UUID().uuidString)")
        #expect(throws: InitialFailureEvidenceError.invalidSourceSHA) {
            try InitialFailureEvidence.prepare(sourceSHA: "not-a-revision", authoredSource: Data(), nativeSource: "", to: directory)
        }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
    private func checkCopyReadEvidence(
        sourceSHA: String, directory: URL, authoredSource: Data, nativeSource: String,
        emitNative: (Data) throws -> String
    ) throws {
        let modelName = "CheckedAdditionPrefixInitialModel"
        let authored = String(decoding: authoredSource, as: UTF8.self)
        let selected = try AuthoredCopySyntax.select(source: authored, modelName: modelName)
        let builder = try syntaxSource(CheckedAdditionPrefixInitialModel.self, in: "../../Sources/UpstreamParity/ValidationModels/CheckedAdditionPrefixInitialModel.swift")
        let (compiled, _) = try builder.compileRetainingSequentialControl(
            retainingScalarCopyRoutes: true, retainingSequentialAssignmentTargets: true)
        let rendered = try compiled.render()
        let program = try CompiledProgram(inputs: selected.resolvedInputs(for: compiled))
        func proof(authored: Data, native: String) throws -> ScalarCopyActionEvidence.Proof? {
            try ScalarCopyActionEvidence.proof(source: builder, compilation: compiled, program: program, rendered: rendered,
                authoredSource: authored, nativeSource: native, modelName: modelName)
        }

        let receiptPrefix = "// SwiftTLA.DirectCopySource.v1 "
        let receipt = try #require(nativeSource.split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }.first { $0.hasPrefix(receiptPrefix) })
        let withoutParserResult = nativeSource.replacingOccurrences(of: receipt, with: "")
        try #require(withoutParserResult != nativeSource)
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try InitialFailureEvidence.prepare(sourceSHA: sourceSHA, authoredSource: authoredSource,
                nativeSource: withoutParserResult, to: directory.appendingPathComponent("missing-parser-result"))
        }
        let copy = "Do(Action.stay) {\n                    Assign(state.first, to: state.last)"
        try #require(authored.components(separatedBy: copy).count == 2)
        let aliased = Data(authored.replacingOccurrences(of: copy, with:
            "let from = state.last\n                Do(Action.stay) {\n                    Assign(state.first, to: from)").utf8)
        let aliasedNative = try emitNative(aliased)
        _ = try #require(try proof(authored: aliased, native: aliasedNative))
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try proof(authored: aliased, native: nativeSource)
        }

        // Both prior declarations copy the same entry value. Only lexical identity changes.
        let physicalRead = "let ___atomic_2_2 = ___atomic_0_0"
        try #require(nativeSource.components(separatedBy: physicalRead).count == 2)
        let wrongRead = nativeSource.replacingOccurrences(of: physicalRead, with: "let ___atomic_2_2 = ___atomic_1_1")
        let action = try #require(program.layout.actions.first { $0.declaration.name == "stay" })
        let positiveRead = try #require(try nativeScalarCopyReads(nativeSource, program: program, authored: .init(source: authored, name: modelName))[action.id]?.last)
        let negativeRead = try #require(try nativeScalarCopyReads(wrongRead, program: program, authored: .init(source: authored, name: modelName))[action.id]?.last)
        #expect(positiveRead.declaration == negativeRead.declaration)
        #expect(positiveRead.reference == .capture(1))
        #expect(negativeRead.reference == .capture(2))
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try proof(authored: authoredSource, native: wrongRead)
        }
    }

}
