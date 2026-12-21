import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ImportedModuleClosureTests {
    @Test("the closure includes transitive imports and excludes disconnected modules")
    func closesDirectImports() throws {
        let edges = [(importing: "Root", imported: "A"), (importing: "A", imported: "B"),
                     (importing: "B", imported: "A"), (importing: "C", imported: "D"),
                     (importing: "A", imported: "B")]
        #expect(try ExportGraph.importClosure(directImports: ["A"], edges: edges) == ["A", "B"])
        #expect(try ExportGraph.importClosure(directImports: ["C", "C"], edges: edges) == ["C", "D"])
        #expect(try ExportGraph.importClosure(directImports: ["Lone"], edges: edges) == ["Lone"])
        #expect(try ExportGraph.importClosure(directImports: [], edges: edges).isEmpty)
    }
}
