import Foundation
import SwiftTLAGateCore
import SwiftTLA
import SwiftTLACompiler
import Testing
import UpstreamParity

struct DictionaryKeyExtensionTests {
    private typealias Fixture = DictionaryKeyExtensionFixture

    @Test func ordinaryGeneratedDictionaryPreservesTwoKeysWithSynthesizedWitnesses() throws {
        let client = try runExternalGeneratedConsumer(files: Fixture.files(
            declaration: Fixture.model, client: Fixture.macroClient, at: nil))
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.contains("Model initial exact=true"), "\(client.output)")
        #expect(client.output.contains("Model after count=2 exact=true"), "\(client.output)")
    }

    @Test(arguments: DictionaryKeyWitnessLocation.allCases)
    func extensionWitnessDoesNotCompile(_ location: DictionaryKeyWitnessLocation) throws {
        let swift = try runExternalGeneratedConsumer(files: Fixture.files(
            declaration: Fixture.plainSwift, client: Fixture.swiftClient, at: location))
        Attachment.record(Array(swift.output.utf8), named: "\(location.rawValue)-swift-witness.log")
        try #require(swift.status == 0, "\(swift.output)")
        try #require(swift.output.contains("Swift keys equal=true count=1 replaced=true"), "\(swift.output)")

        let client = try runExternalGeneratedConsumer(files: Fixture.files(
            declaration: Fixture.model, client: Fixture.macroClient, at: location))
        Attachment.record(Array(client.output.utf8), named: "\(location.rawValue)-macro-witness.log")
        // The machine keys a Swift Dictionary by the author's type, so a hand-written witness must not compile.
        try #require(client.status != 0, "\(client.output)")
        #expect(client.output.contains("invalid redeclaration of '=='")
            || client.output.contains("[customEqualityInModelState] at validation types.ExtensionDictionaryKeys.Key."),
                "\(client.output)")
    }

    @Test(arguments: [false, true])
    func nestedDictionaryKeepsTwoKeysOrRejectsAWitness(customWitness: Bool) throws {
        let client = try runExternalGeneratedConsumer(files: Fixture.files(
            declaration: Fixture.nestedModel, client: Fixture.nestedMacroClient, at: customWitness ? .separateFile : nil))
        Attachment.record(Array(client.output.utf8), named: "nested-dictionary-\(customWitness ? "extension" : "control").log")
        if customWitness {
            try #require(client.status != 0, "\(client.output)")
            #expect(client.output.contains("invalid redeclaration of '=='"), "\(client.output)")
            return
        }
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.contains("Model initial exact=true"), "\(client.output)")
        #expect(client.output.contains("Model after count=2 exact=true"), "\(client.output)")
    }

    @Test(arguments: DictionaryKeyWitnessLocation.allCases)
    func sourceExportPreservesFormalKeyActionOrRejectsVisibleWitness(_ location: DictionaryKeyWitnessLocation) throws {
        let original = try CheckedTurn(source: Fixture.model, declaration: "ExtensionDictionaryKeys")
        #expect(try original.action("insert") == "insert")
        let source = Fixture.declarationFile(Fixture.model, at: location)
        var files = [("KeyModel.swift", source)]
        if location == .separateFile {
            // The declaration alone has no witness. The module check sees both files.
            let rendered = try CheckedTurn(source: source, declaration: "ExtensionDictionaryKeys")
            #expect(rendered.bundle.tla == original.bundle.tla)
            #expect(rendered.bundle.cfg == original.bundle.cfg)
            files.append(("KeyWitness.swift", Fixture.witness))
        } else {
            // The declaration-only compiler sees witnesses written directly on the key.
            let inline = source.replacingOccurrences(of: "let group: Bool", with: """
                let group: Bool
                static func == (lhs: Self, rhs: Self) -> Bool { lhs.group == rhs.group }
                """)
            do {
                _ = try CompiledModel(source: inline, declarationNamed: "ExtensionDictionaryKeys")
                Issue.record("Accepted a handwritten equality witness")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .customEqualityInModelState)
                #expect(diagnostic.path == "types.ExtensionDictionaryKeys.Key")
            }
        }
        let result = Gate.check(sources: files)
        for word in ["==", "hash"] {
            #expect(result.diagnostics.contains { $0.message.contains("`ExtensionDictionaryKeys.Key` has a hand-written `\(word)") })
        }
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func exportedInsertReachesTwoDistinctFormalKeys() throws {
        let rendered = try CheckedTurn(source: Fixture.model, declaration: "ExtensionDictionaryKeys")
        let bundle = rendered.bundle
        let action = try rendered.action("insert")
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
