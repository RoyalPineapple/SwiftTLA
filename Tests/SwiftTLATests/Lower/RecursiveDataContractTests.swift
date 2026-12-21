import Foundation
import SwiftParser
import SwiftTLAExport
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompilerSupport
@testable import SwiftTLACompiler

/// A model can hold an `indirect enum`, build it in its steps, and read it with recursive helper functions that
/// `switch` over its payloads. A value record that contains itself through a collection is rejected.
///
/// The TLA+ encoding is TLA+'s own for trees: an enum case with a payload is a record tagged with the case name,
/// `[tag |-> "node", values |-> <<l, k, r>>]`, a case without a payload is the tag alone, a `switch` is a test
/// on the tag with a `LET` for each binding, and the exported `TypeOK` checks a recursive value with a `RECURSIVE`
/// predicate, since the set of all trees is infinite. The expected text below is written by hand.
@Suite("Recursive data keeps its Swift meaning in the machine and its TLA+ meaning in the export")
struct RecursiveDataContractTests {
    typealias Tree = SearchTreeProbe.Tree
    static let fixture = "RecursiveDataFixtures.swift"
    static var fixtureURL: URL {
        testSourceFile(fixture)
    }

    static func searchTreeExport() throws -> String {
        try checkedModel(source: String(contentsOf: fixtureURL, encoding: .utf8), declaration: "SearchTreeProbe").exported().tla
    }

    @Test("an enum with payloads resolves to a named type whose cases the type table holds")
    func variantTypeTable() throws {
        let file = Parser.parse(source: try String(contentsOf: Self.fixtureURL, encoding: .utf8))
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "SearchTreeProbe" })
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

    /// Fails without the type table (the fixture does not build: `Tree` is an unregistered type), without `switch`
    /// in a helper (the helper body is rejected), and when a payload binding reads the wrong position (the tree is
    /// not a search tree, so `contains` misses an inserted key).
    @Test("the generated machine stores the authored Tree and computes what the Swift helpers compute")
    func machineAgreesWithTheSwiftHelpers() throws {
        var machine = try SearchTreeProbe.Machine.makeMachine()
        #expect(machine.state.tree == .leaf)
        try machine.send(.insertTwo)
        try machine.send(.insertOne)
        try machine.send(.insertThree)
        #expect(machine.state.tree == .node(.node(.leaf, 1, .leaf), 2, .node(.leaf, 3, .leaf)))
        #expect(machine.state.tree == SearchTreeProbe.insert(SearchTreeProbe.insert(
            SearchTreeProbe.insert(.leaf, 2), 1), 3))
        #expect(SearchTreeProbe.size(machine.state.tree) == 3)
        try machine.send(.insertTwo)
        #expect(machine.state.tree == .node(.node(.leaf, 1, .leaf), 2, .node(.leaf, 3, .leaf)))
    }

    /// The hand count in `SearchTreeProbe`'s documentation: 15 trees.
    @Test("the checked graph has the hand-counted 15 trees and keeps both invariants")
    func checkedGraphHasTheHandCountedTrees() throws {
        let graph = try CheckRequest<SearchTreeProbe.Machine>(
            "trees", checking: Set(SearchTreeProbe.Machine.Property.allCases)).explore(maximumStates: 1_000)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 15)
    }

    /// Fails without the String conversions at the case and at the `switch` (the fixture does not build: the case
    /// takes a Swift `String`, the machine computes with formal strings).
    @Test("a labelled String payload is the author's String in the machine and a labelled field in the export")
    func stringPayload() throws {
        var machine = try NamedEventProbe.Machine.makeMachine()
        try machine.send(.start)
        try machine.send(.repeatLast)
        #expect(machine.state.event == .named(label: "go", count: 2))
        #expect(NamedEventProbe.Event.named(label: "go", count: 2).tlaValue == .record(TLARecord([
            .init("tag", .string("named")), .init("label", "go".tlaValue), .init("count", .int(2)),
        ])))
        let tla = try checkedModel(source: String(contentsOf: Self.fixtureURL, encoding: .utf8), declaration: "NamedEventProbe").exported().tla
        #expect(tla.contains("[tag |-> \"named\", label |-> \"go\", count |-> 1]"), "\(tla)")
        // The helper's parameter shares the state variable's name, so the export renames it (TLA+ does not let a
        // definition's parameter hide a variable); the switch reads the renamed parameter.
        let (label, event) = try Self.definition(of: "label", in: tla)
        #expect(event != "event", "\(tla)")
        #expect(label.contains("IF \(event).tag = \"none\" THEN \"\" ELSE LET text == \(event).label IN text"), "\(tla)")
    }

    /// An exported definition and the name it gives its first parameter: `name(parameter, ...) == ...`.
    static func definition(of helper: String, in tla: String) throws -> (line: Substring, firstParameter: String) {
        let line = try #require(tla.split(separator: "\n").first {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix(helper + "(") && $0.contains(") == ")
        }, "\(tla)")
        let open = try #require(line.firstIndex(of: "("))
        let rest = line[line.index(after: open)...]
        return (line, String(rest.prefix { $0 != "," && $0 != ")" }))
    }

    @Test("a tree's formal value is the tagged record, and it reads back")
    func formalValueRoundTrip() throws {
        let tree = Tree.node(.leaf, 7, .leaf)
        let leaf = TLAValue.record(TLARecord([.init("tag", .string("leaf"))]))
        #expect(tree.tlaValue == .record(TLARecord([
            .init("tag", .string("node")), .init("values", .tuple([leaf, .int(7), leaf])),
        ])))
        #expect(Tree(formalValue: tree.tlaValue) == tree)
        #expect(Tree(formalValue: .record(TLARecord([.init("tag", .string("node"))]))) == nil)
    }

    @Test("an enum case is a tagged record in the export, and a switch tests the tag")
    func searchTreeExport() throws {
        let tla = try Self.searchTreeExport()
        // A case without a payload is the tag alone; the start state holds it.
        #expect(tla.contains("tree = [tag |-> \"leaf\"]"), "\(tla)")
        // A case with a payload carries its values in order.
        #expect(tla.contains("[tag |-> \"node\", values |-> <<[tag |-> \"leaf\"], value, [tag |-> \"leaf\"]>>]"), "\(tla)")
        // The helpers recurse, as TLA+ RECURSIVE operators.
        for signature in ["insert(_, _)", "size(_)", "contains(_, _)"] {
            #expect(tla.components(separatedBy: "\n").contains("RECURSIVE \(signature)"), "\(tla)")
        }
        // Each payload binding reads its own position from the renamed parameter.
        let (size, sizeTree) = try Self.definition(of: "size", in: tla)
        #expect(sizeTree != "tree", "\(tla)")
        #expect(size.contains("size(\(sizeTree)) == IF \(sizeTree).tag = \"leaf\" THEN 0 ELSE "
            + "LET left2 == \(sizeTree).values[1] IN LET right2 == \(sizeTree).values[3] IN size(left2) + 1 + size(right2)"),
            "\(tla)")
        let (insert, insertTree) = try Self.definition(of: "insert", in: tla)
        #expect(insertTree != "tree", "\(tla)")
        #expect(insert.contains("LET left == \(insertTree).values[1] IN LET key == \(insertTree).values[2] IN "
            + "LET right == \(insertTree).values[3] IN"), "\(tla)")
        // A wildcard binds nothing.
        #expect(!tla.contains("_ == "), "\(tla)")
    }

    @Test("TypeOK checks a recursive value with a RECURSIVE predicate, not set membership")
    func searchTreeTypeOK() throws {
        let tla = try Self.searchTreeExport()
        #expect(tla.contains("RECURSIVE IsRecursiveValue(_)"), "\(tla)")
        #expect(tla.contains("TypeOK == IsRecursiveValue(tree)"), "\(tla)")
        let (predicate, item) = try Self.definition(of: "IsRecursiveValue", in: tla)
        #expect(predicate.contains("IF \(item).tag = \"leaf\" THEN DOMAIN \(item) = {\"tag\"} ELSE "
            + "IF \(item).tag = \"node\" THEN DOMAIN \(item) = {\"tag\", \"values\"} /\\ Len(\(item).values) = 3 "
            + "/\\ IsRecursiveValue(\(item).values[1]) /\\ \(item).values[2] \\in Int "
            + "/\\ IsRecursiveValue(\(item).values[3]) ELSE FALSE"), "\(tla)")
    }

    @Test("TypeOK checks a nonrecursive nested payload inline without a forward reference")
    func nestedVariantTypeOKChecksPayloadInline() throws {
        typealias Model = NestedVariantTypeOKProbe
        var machine = try Model.Machine.makeMachine()
        #expect(machine.state.envelope == .empty)
        try machine.send(.store)
        #expect(machine.state.envelope == .nested(.number(1)))

        let tla = try checkedModel(source: String(contentsOf: Self.fixtureURL, encoding: .utf8), declaration: "NestedVariantTypeOKProbe").exported().tla
        #expect(tla.contains("IF envelope.tag = \"nested\" THEN DOMAIN envelope = {\"tag\", \"values\"} "
            + "/\\ Len(envelope.values) = 1 /\\ (IF envelope.values[1].tag = \"empty\" THEN DOMAIN envelope.values[1] = {\"tag\"} "
            + "ELSE IF envelope.values[1].tag = \"number\" THEN DOMAIN envelope.values[1] = {\"tag\", \"values\"} "
            + "/\\ Len(envelope.values[1].values) = 1 /\\ envelope.values[1].values[1] \\in Int ELSE FALSE) ELSE FALSE"))
    }

    /// Decision 3. Fails without the rule: `Tree.all` is not a domain the parser reads, and the model is rejected
    /// with the generic initialization message instead.
    @Test("a start chosen from every tree is rejected and asks for an explicit finite domain")
    func startFromEveryTreeIsRejected() throws {
        let source = """
            @TLAModel
            struct TreeStart {
                indirect enum Tree: Hashable, Sendable { case leaf; case node(Tree, Tree) }
                var tree: Tree = #anyOf(Tree.all)
                @Action mutating func keep() throws { try #when(true) }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        do {
            _ = try ModelSourceCompiler.parseForExpansion(declaration).model
            Issue.record("a start from every tree compiled")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.contains("Tree has no finite domain of all its values"), "\(diagnostic.message)")
            #expect(diagnostic.message.contains("explicit finite domain"), "\(diagnostic.message)")
        }
    }

    @Test("a Swift record that contains itself through an array is rejected during compilation")
    func rejectsRecursiveRecordShape() throws {
        do {
            _ = try CompiledModel(fixtureSource: RecursiveDataProbeSource.nestedNode,
                declarationNamed: RecursiveDataProbeSource.nestedNodeName)
            Issue.record("Expected compilation to reject the recursive Node record")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedGeneratedValueShape)
            #expect(diagnostic.stage == .lowering)
            #expect(diagnostic.path == "nativeMachine.types.Node")
            #expect(diagnostic.actual == "recursive Swift record requires a finite nonrecursive field shape")
        }
    }
}
