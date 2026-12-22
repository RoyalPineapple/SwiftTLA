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
        let bundle = try exported.comparisonBundle(checking: [TLAName("asTally")!], checkDeadlock: false)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try GeneratedTLCOracle.retainGeneratedInputs(bundle, in: directory)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)) ==
            ["SafetyCounter.cfg", "SafetyCounter.tla", "Tally.tla"])
        let written = try String(contentsOf: directory.appendingPathComponent("SafetyCounter.cfg"), encoding: .utf8)
        #expect(written == "SPECIFICATION Spec\nCONSTANT limit = 8\nINVARIANT TypeOK\nPROPERTY asTally\nCHECK_DEADLOCK FALSE\n")
    }

    @Test func sharedTargetsInNestedRefinementsAreWrittenOnce() throws {
        let result = Gate.check(source: """
            @TLAModel struct Base {
                private(set) var value = 0
                @Action mutating func add() { value += 1 }
            }
            @TLAModel struct Middle {
                private(set) var value = 0
                @Action mutating func add() { value += 1 }
                @Refinement var base: Base { Base(value: value) }
            }
            @TLAModel struct Detailed {
                private(set) var value = 0
                @Action mutating func add() { value += 1 }
                @Refinement var base: Base { Base(value: value) }
                @Refinement var middle: Middle { Middle(value: value) }
            }
            """, file: "Shared.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Detailed" })
        let bundle = try model.exported().comparisonBundle(checking: [], checkDeadlock: false)
        #expect(bundle.imports.map(\.name) == ["Base", "Middle"])
        #expect(bundle.root.cfg?.contains("PROPERTY") == false)
    }
}

extension ExportComparisonTests {
    @Test func linkedIdentityTracksTargetChangesAndSurvivesCheckSelection() throws {
        let native = CompilationIdentity(value: "machine")
        func bundle(_ increment: Int, deadlock: Bool = false) throws -> TLAModuleBundle {
            let result = Gate.check(source: """
                @TLAModel struct Base {
                    private(set) var value = 0
                    @Action mutating func add() { value += \(increment) }
                }
                @TLAModel struct Detailed {
                    private(set) var value = 0
                    @Action mutating func add() { value += 1 }
                    @Refinement var base: Base { Base(value: value) }
                }
                """, file: "Linked.swift")
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            let model = try #require(result.models.first { $0.name.swift == "Detailed" })
            return try model.exported().comparisonBundle(checking: [], checkDeadlock: deadlock, identity: native)
        }
        let first = try bundle(1)
        let changed = try bundle(2)
        #expect(first.root.tla == changed.root.tla)
        #expect(first.imports != changed.imports)
        guard case .compiled(let linked, _, _) = first.provenance,
              case .compiled(let different, _, _) = changed.provenance else {
            Issue.record("Missing compiled provenance")
            return
        }
        #expect(linked != native)
        #expect(different != linked)
        #expect(try bundle(1, deadlock: true).provenance == first.provenance)
    }
}
