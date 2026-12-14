import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The modules an export bundles that `CompiledModuleImports.selectedNames` found before the generated
/// machine replaced it: the direct imports and every module they reach through import edges. Kept here
/// only as the witness.
private func handWrittenImportClosure(_ directImports: [String], _ edges: [(importing: String, imported: String)])
    -> Set<String> {
    var selected = Set(directImports)
    var pending = directImports
    while let name = pending.popLast() {
        for edge in edges where edge.importing == name {
            if selected.insert(edge.imported).inserted { pending.append(edge.imported) }
        }
    }
    return selected
}

/// An export bundles exactly the modules its direct imports reach through import edges, as the
/// hand-written worklist found them.
struct ImportedModuleClosureTests {
    private static let names = ["A", "B", "C", "D"]

    @Test("the closure is the hand-written one on every import graph of three modules and every set of direct imports")
    func agreesOnEverySmallGraph() throws {
        let names = Array(Self.names.prefix(3))
        for graph in NumberedDependencies.all(count: 3) {
            let edges = graph.enumerated().flatMap { source, targets in
                targets.map { (importing: names[source], imported: names[$0 - 1]) }
            }
            for chosen in 0..<(1 << 3) {
                let direct = names.indices.filter { chosen & (1 << $0) != 0 }.map { names[$0] }
                #expect(try ExportGraph.importClosure(directImports: direct, edges: edges)
                    == handWrittenImportClosure(direct, edges), "\(edges), \(direct)")
            }
        }
    }

    @Test("hand-written closures: direct imports, transitive imports, names outside the bundle, repeats")
    func handWrittenClosures() throws {
        let edges = [(importing: "Root", imported: "A"), (importing: "A", imported: "B"),
                     (importing: "B", imported: "A"), (importing: "C", imported: "D"),
                     (importing: "A", imported: "B")]
        #expect(try ExportGraph.importClosure(directImports: ["A"], edges: edges) == ["A", "B"])
        #expect(try ExportGraph.importClosure(directImports: ["C", "C"], edges: edges) == ["C", "D"])
        #expect(try ExportGraph.importClosure(directImports: ["Lone"], edges: edges) == ["Lone"])
        #expect(try ExportGraph.importClosure(directImports: [], edges: edges).isEmpty)
    }
}
