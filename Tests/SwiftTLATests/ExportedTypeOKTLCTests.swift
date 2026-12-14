import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

/// TLC checks the exported `TypeOK` in every run, so a translation that writes a value outside its Swift
/// type is caught even where the author wrote no invariant that reads it.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct ExportedTypeOKTLCTests {
    private static var source: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("AuthoredStorageFixtures.swift")
    }

    @Test("TLC finds no TypeOK violation in the faithful export", .enabled(if: pinnedTLCIsInstalled))
    func faithfulExportKeepsItsTypes() throws {
        let rendered = try CompiledModel(contentsOf: Self.source, declarationNamed: "AuthoredStorageModel").render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        #expect(bundle.cfg.contains("INVARIANT TypeOK"), "\(bundle.cfg)")
        let (outcome, output) = try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) },
            root: bundle.root.name, cfg: bundle.cfg, id: "typeok-faithful")
        #expect(outcome == .completed, "\(output)")
    }

    @Test("TLC reports TypeOK violated when the rendered step writes a value outside the enumeration",
          .enabled(if: pinnedTLCIsInstalled))
    func mistranslatedStepBreaksTypeOK() throws {
        // The rendered step of `link` writes `{"b"}`, a set of `Node`. A mistranslation that writes a value
        // that is not a `Node` keeps the module well formed, and no authored invariant reads `links`.
        let rendered = try CompiledModel(contentsOf: Self.source, declarationNamed: "AuthoredStorageModel").render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        var lines = bundle.root.tla.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let step = try #require(lines.firstIndex { $0.hasPrefix("link") && $0.contains("{\"b\"}") }, "\(bundle.root.tla)")
        lines[step] = lines[step].replacingOccurrences(of: "{\"b\"}", with: "{\"c\"}")
        let modules = [(name: bundle.root.name, tla: lines.joined(separator: "\n"))]
            + bundle.imports.map { (name: $0.name, tla: $0.tla) }
        let (outcome, output) = try pinnedTLCRun(modules: modules, root: bundle.root.name, cfg: bundle.cfg,
                                                 id: "typeok-mistranslated")
        #expect(outcome != .completed, "\(output)")
        #expect(output.contains("Invariant TypeOK is violated"), "\(output)")
    }
}
