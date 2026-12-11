import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompilerSupport
@testable import SwiftTLANativeCompiler

/// Recursive data: a model holds an `indirect enum` or a struct that contains itself through a collection, builds
/// it in its steps and reads it with recursive helper functions that `switch` over it with payload bindings.
///
/// The TLA+ encoding is TLA+'s own for trees: an enum case with a payload is a record tagged with the case name,
/// `[tag |-> "node", values |-> <<l, k, r>>]`, a case without a payload is the tag alone, a `switch` is a `CASE`
/// on the tag with a `LET` for each binding, and the exported `TypeOK` checks a recursive value with a `RECURSIVE`
/// predicate, since the set of all trees is infinite. The expected text below is written by hand.
@Suite("Recursive data keeps its Swift meaning in the machine and its TLA+ meaning in the export")
struct RecursiveDataContractTests {
    static func compiled(_ source: String, _ name: String) throws -> CompiledModel {
        try CompiledModel(source: source, declarationNamed: name)
    }

    /// The type table: `Tree` is `.named("Tree")` wherever it occurs, and the table gives its cases, so the type of a
    /// recursive value is a finite tree with a back-reference by name.
    @Test("an enum with payloads resolves to a named type whose cases the type table holds")
    func variantTypeTable() throws {
        let file = Parser.parse(source: RecursiveDataProbeSource.searchTree)
        let model = try #require(file.statements.first?.item.as(EnumDeclSyntax.self))
        let metadata = try SourceDeclarationTypes.metadata(in: model.memberBlock.members, actionNamespace: "Action")
        let resolver = SourceTypeResolver(metadata: metadata)
        #expect(try resolver.resolve("Tree") == .named("Tree"))
        #expect(try resolver.resolve("[Tree]") == .array(.named("Tree")))
        let tree = try #require(resolver.enums.variants["Tree"])
        #expect(tree.cases == [
            CompiledVariantCase(name: "leaf", labels: nil, payload: []),
            CompiledVariantCase(name: "node", labels: nil, payload: [.named("Tree"), .int, .named("Tree")]),
        ])
        #expect(tree.cases.map(\.recordFieldNames) == [["tag"], ["tag", "values"]])
        #expect(resolver.enums.isRecursiveVariant("Tree"))
        #expect(resolver.enums.cases["Tree"] == nil)
    }

    @Test("an enum with payloads must declare Hashable and label all its payload values or none", arguments: [
        ("indirect enum Tree { case leaf; case node(Tree, Tree) }", "declares Hashable"),
        ("indirect enum Tree: Hashable { case leaf; case node(left: Tree, Tree) }", "label all or none"),
        ("indirect enum Tree: Hashable { case leaf; case node(tag: Int) }", "labels a payload value `tag`"),
    ])
    func variantDeclarationRules(declaration: String, rule: String) throws {
        let file = Parser.parse(source: "enum Model {\n\(declaration)\n}")
        let model = try #require(file.statements.first?.item.as(EnumDeclSyntax.self))
        let resolver = SourceTypeResolver(metadata: try SourceDeclarationTypes.metadata(in: model.memberBlock.members))
        #expect(resolver.enums.variants["Tree"] == nil)
        do {
            _ = try resolver.resolve("Tree")
            Issue.record("Tree resolved")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.actual.contains(rule), "\(diagnostic)")
        }
    }

    @Test("a model with an indirect enum in its state, built and read by recursive helpers, compiles")
    func searchTreeCompiles() throws {
        _ = try Self.compiled(RecursiveDataProbeSource.searchTree, RecursiveDataProbeSource.searchTreeName)
    }

    @Test("a model with a struct that holds an array of itself compiles")
    func nestedNodeCompiles() throws {
        _ = try Self.compiled(RecursiveDataProbeSource.nestedNode, RecursiveDataProbeSource.nestedNodeName)
    }

    @Test("an enum case is a tagged record in the export, and a switch is a CASE on the tag")
    func searchTreeExport() throws {
        let tla = try Self.compiled(RecursiveDataProbeSource.searchTree, RecursiveDataProbeSource.searchTreeName)
            .render().tlaBundle.root.tla
        // A case without a payload is the tag alone; the start state holds it.
        #expect(tla.contains("tree = [tag |-> \"leaf\"]"), "\(tla)")
        // A case with a payload carries its values in order.
        #expect(tla.contains("[tag |-> \"node\", values |-> <<[tag |-> \"leaf\"], value, [tag |-> \"leaf\"]>>]"), "\(tla)")
        // The helpers recurse, as TLA+ RECURSIVE operators.
        let recursive = try #require(tla.split(separator: "\n").first { $0.hasPrefix("RECURSIVE ") }, "\(tla)")
        for signature in ["insert(_, _)", "size(_)", "contains(_, _)"] {
            #expect(recursive.contains(signature), "\(signature) is missing from \(recursive)")
        }
        // A switch is a CASE on the tag; each payload binding is a LET over the values.
        #expect(tla.contains("CASE (tree).tag = \"leaf\" -> "), "\(tla)")
        #expect(tla.contains("[] (tree).tag = \"node\" -> "), "\(tla)")
        #expect(tla.contains("LET left == ((tree).values)[1]"), "\(tla)")
        #expect(tla.contains("right == ((tree).values)[3]"), "\(tla)")
        // A wildcard binds nothing.
        #expect(!tla.contains("_ == "), "\(tla)")
    }

    @Test("TypeOK checks a recursive value with a RECURSIVE predicate, not set membership")
    func searchTreeTypeOK() throws {
        let tla = try Self.compiled(RecursiveDataProbeSource.searchTree, RecursiveDataProbeSource.searchTreeName)
            .render().tlaBundle.root.tla
        #expect(tla.contains("RECURSIVE __SwiftTLATypeOKIsTree(_)"), "\(tla)")
        #expect(tla.contains("/\\ __SwiftTLATypeOKIsTree(tree)"), "\(tla)")
        #expect(tla.contains("""
            __SwiftTLATypeOKIsTree(__SwiftTLATypeOKValue) ==
                \\/ __SwiftTLATypeOKValue = [tag |-> "leaf"]
                \\/ /\\ DOMAIN __SwiftTLATypeOKValue = {"tag", "values"}
                   /\\ __SwiftTLATypeOKValue["tag"] = "node"
                   /\\ DOMAIN __SwiftTLATypeOKValue["values"] = {1, 2, 3}
            """), "\(tla)")
    }

    @Test("a recursive struct exports as a nested record")
    func nestedNodeExport() throws {
        let tla = try Self.compiled(RecursiveDataProbeSource.nestedNode, RecursiveDataProbeSource.nestedNodeName)
            .render().tlaBundle.root.tla
        #expect(tla.contains("root = [value |-> 0, children |-> <<>>]"), "\(tla)")
        #expect(tla.contains("RECURSIVE __SwiftTLATypeOKIsNode(_)"), "\(tla)")
    }
}
