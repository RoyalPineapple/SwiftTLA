import Foundation
import SwiftTLA
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import UpstreamParity

struct ExportComparisonTests {
    @Test func theOracleReceivesTheSelectedCheckAndTheTargetModule() throws {
        let fixtures = packageRoot().appendingPathComponent("Tests/GateTests/Models")
        let sources = try ["SafetyCounter.swift", "Tally.swift"].map { file in
            (file, try String(contentsOf: fixtures.appendingPathComponent(file), encoding: .utf8))
        }
        let result = Gate.check(sources: sources, values: ["limit": "8"])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "SafetyCounter" })
        let exported = try model.exported()
        let cfg = try exported.checks.selecting([TLAName("asTally")!], checkDeadlock: false)
        let root = exported.identifiers.module.text
        let bundle = TLAModuleBundle.external(
            root: .init(name: root, tla: exported.tla, cfg: cfg),
            imports: exported.imports.values.map { .init(name: $0.identifiers.module.text, tla: $0.tla) },
            dependencies: exported.imports.map { instance, target in
                .init(importingModule: root, importedModule: target.identifiers.module.text, structuralPath: [instance.text])
            })
        try bundle.validateDeclaredClosure()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try GeneratedTLCOracle.retainGeneratedInputs(bundle, in: directory)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)) ==
            ["SafetyCounter.cfg", "SafetyCounter.tla", "Tally.tla"])
        let written = try String(contentsOf: directory.appendingPathComponent("SafetyCounter.cfg"), encoding: .utf8)
        #expect(written == "SPECIFICATION Spec\nCONSTANT limit = 8\nINVARIANT TypeOK\nPROPERTY asTally\nCHECK_DEADLOCK FALSE\n")
    }
}
