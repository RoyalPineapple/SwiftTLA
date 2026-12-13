import SwiftTLA
import SwiftTLANativeCompiler
import Testing

struct DictionaryKeyExtensionTests {
    private typealias Fixture = DictionaryKeyExtensionFixture

    @Test func ordinaryGeneratedDictionaryPreservesTwoKeysWithSynthesizedWitnesses() throws {
        let client = try runExternalGeneratedConsumer(files: Fixture.files(
            declaration: Fixture.model, client: Fixture.macroClient, at: nil))
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.contains("Formal dictionary exact=true"), "\(client.output)")
        #expect(client.output.contains("Model initial exact=true"), "\(client.output)")
        #expect(client.output.contains("Model after count=2 exact=true"), "\(client.output)")
    }

    @Test(arguments: DictionaryKeyWitnessLocation.allCases)
    func extensionWitnessCannotSilentlyMergeGeneratedDictionaryKeys(_ location: DictionaryKeyWitnessLocation) throws {
        let swift = try runExternalGeneratedConsumer(files: Fixture.files(
            declaration: Fixture.plainSwift, client: Fixture.swiftClient, at: location))
        Attachment.record(Array(swift.output.utf8), named: "\(location.rawValue)-swift-witness.log")
        try #require(swift.status == 0, "\(swift.output)")
        try #require(swift.output.contains("Swift keys equal=true count=1 replaced=true"), "\(swift.output)")

        let client = try runExternalGeneratedConsumer(files: Fixture.files(
            declaration: Fixture.model, client: Fixture.macroClient, at: location))
        Attachment.record(Array(client.output.utf8), named: "\(location.rawValue)-macro-witness.log")
        if client.status != 0 {
            #expect(client.output.contains("[customEqualityInModelState] at validation types.ExtensionDictionaryKeys.Key."),
                    "\(client.output)")
            return
        }
        #expect(client.output.contains("Formal dictionary exact=true"), "\(client.output)")
        #expect(client.output.contains("Model initial exact=true"), "\(client.output)")
        #expect(client.output.contains("Model after count=2 exact=true")
            || client.output.contains("Dictionary projection refused unchanged=true"), "\(client.output)")
    }

    @Test(arguments: [false, true])
    func nestedOrdinaryDictionaryChecksInsertionBeforeReplacingRecord(customWitness: Bool) throws {
        let client = try runExternalGeneratedConsumer(files: Fixture.files(
            declaration: Fixture.nestedModel, client: Fixture.nestedMacroClient, at: customWitness ? .separateFile : nil))
        Attachment.record(Array(client.output.utf8), named: "nested-dictionary-\(customWitness ? "extension" : "control").log")
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.contains("Formal dictionary exact=true"), "\(client.output)")
        #expect(client.output.contains("Model initial exact=true"), "\(client.output)")
        let expected = customWitness ? "Dictionary projection refused unchanged=true" : "Model after count=2 exact=true"
        #expect(client.output.contains(expected), "\(client.output)")
    }

    @Test(arguments: DictionaryKeyWitnessLocation.allCases)
    func sourceExportPreservesFormalKeyActionOrRejectsVisibleWitness(_ location: DictionaryKeyWitnessLocation) throws {
        let original = try CompiledModel(source: Fixture.model, declarationNamed: "ExtensionDictionaryKeys").render()
        try #require(original.actions.contains { $0.sourceName == "insert" })

        // The source exporter receives one source file. In the separate-file case that file has no witness text.
        let source = Fixture.declarationFile(Fixture.model, at: location)
        do {
            let rendered = try CompiledModel(source: source, declarationNamed: "ExtensionDictionaryKeys").render()
            #expect(rendered.tlaBundle.tla == original.tlaBundle.tla)
            #expect(rendered.tlaBundle.cfg == original.tlaBundle.cfg)
        } catch let diagnostic as CompilationDiagnostic {
            #expect(location == .sameFile)
            #expect(diagnostic.code == .customEqualityInModelState)
            #expect(diagnostic.path == "types.ExtensionDictionaryKeys.Key")
        }
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func exportedInsertReachesTwoDistinctFormalKeys() throws {
        let rendered = try CompiledModel(source: Fixture.model, declarationNamed: "ExtensionDictionaryKeys").render()
        let bundle = rendered.tlaBundle
        let action = try #require(rendered.actions.first { $0.sourceName == "insert" }).emittedBaseName
        func number(_ value: Int) -> String {
            bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value)
        }
        let probe = "ExtensionDictionaryKeysProbe"
        let source = """
            ---- MODULE \(probe) ----
            EXTENDS \(bundle.root.name), TLC
            FirstKey == [group |-> FALSE, id |-> \(number(1))]
            SecondKey == [group |-> FALSE, id |-> \(number(2))]
            ProbeNext == (DOMAIN entries = {FirstKey}) /\\ \(action)
            Expected ==
                IF DOMAIN entries = {FirstKey} THEN entries[FirstKey] = \(number(11))
                ELSE IF DOMAIN entries = {FirstKey, SecondKey}
                    THEN /\\ entries[FirstKey] = \(number(11))
                         /\\ entries[SecondKey] = \(number(22))
                    ELSE FALSE
            ExpectedStates == TLCGet("stats").distinct = 2
            ====
            """
        let cfg = """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT Expected
            POSTCONDITION ExpectedStates
            """
        var dependencies: [TLAModuleBundle.ModuleDependency] = [
            .init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])
        ]
        if case .compiled(_, _, let imports) = bundle.provenance { dependencies += imports }
        let result = try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) } + [(probe, source)],
            root: probe, cfg: cfg, id: "extension-dictionary-formal-keys", dependencies: dependencies)
        try #require(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · two-formal-keys · TLC=completed")
    }
}
