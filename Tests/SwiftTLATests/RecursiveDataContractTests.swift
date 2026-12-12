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
    typealias Tree = SearchTreeProbe.Tree
    static let fixture = "RecursiveDataFixtures.swift"
    static var fixtureURL: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(fixture)
    }

    static func searchTreeExport() throws -> String {
        try compiledFixture(SearchTreeProbe.self, in: fixture).render().tlaBundle.root.tla
    }

    @Test("an enum with payloads resolves to a named type whose cases the type table holds")
    func variantTypeTable() throws {
        let file = Parser.parse(source: try String(contentsOf: Self.fixtureURL, encoding: .utf8))
        let model = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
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
        let graph = try SearchTreeProbe.Machine.ValidationScenario.run(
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
        let tla = try compiledFixture(NamedEventProbe.self, in: Self.fixture).render().tlaBundle.root.tla
        #expect(tla.contains("[tag |-> \"named\", label |-> \"go\", count |-> 1]"), "\(tla)")
        // The helper's parameter shares the state variable's name, so the export renames it (TLA+ does not let a
        // definition's parameter hide a variable); the switch reads the renamed parameter.
        let (label, event) = try Self.definition(of: "label", in: tla)
        #expect(event != "event", "\(tla)")
        #expect(label.contains("(CASE (\(event)).tag = \"none\" -> \"\" [] (\(event)).tag = \"named\" -> "
            + "(LET text == (\(event)).label IN text))"), "\(tla)")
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

    @Test("an enum case is a tagged record in the export, and a switch is a CASE on the tag")
    func searchTreeExport() throws {
        let tla = try Self.searchTreeExport()
        // A case without a payload is the tag alone; the start state holds it.
        #expect(tla.contains("tree = [tag |-> \"leaf\"]"), "\(tla)")
        // A case with a payload carries its values in order.
        #expect(tla.contains("[tag |-> \"node\", values |-> <<[tag |-> \"leaf\"], value, [tag |-> \"leaf\"]>>]"), "\(tla)")
        // The helpers recurse, as TLA+ RECURSIVE operators.
        let recursive = try #require(tla.split(separator: "\n").first { $0.hasPrefix("RECURSIVE ") && $0.contains("insert") },
            "\(tla)")
        for signature in ["insert(_, _)", "size(_)", "contains(_, _)"] {
            #expect(recursive.contains(signature), "\(signature) is missing from \(recursive)")
        }
        // A switch is a CASE on the tag; each payload binding is a LET over the values. The helper's parameter
        // shares the state variable's name, so the export renames it.
        let (size, sizeTree) = try Self.definition(of: "size", in: tla)
        #expect(sizeTree != "tree", "\(tla)")
        #expect(size.contains("size(\(sizeTree)) == (CASE (\(sizeTree)).tag = \"leaf\" -> 0 [] (\(sizeTree)).tag = \"node\" -> "
            + "(LET left == (\(sizeTree)).values[1] right == (\(sizeTree)).values[3] IN ((size(left) + 1) + size(right))))"),
            "\(tla)")
        let (insert, insertTree) = try Self.definition(of: "insert", in: tla)
        #expect(insertTree != "tree", "\(tla)")
        #expect(insert.contains("(LET left == (\(insertTree)).values[1] key == (\(insertTree)).values[2] "
            + "right == (\(insertTree)).values[3] IN"),
            "\(tla)")
        // A wildcard binds nothing.
        #expect(!tla.contains("_ == "), "\(tla)")
    }

    @Test("TypeOK checks a recursive value with a RECURSIVE predicate, not set membership")
    func searchTreeTypeOK() throws {
        let tla = try Self.searchTreeExport()
        #expect(tla.contains("RECURSIVE __SwiftTLATypeOKIsTree(_)"), "\(tla)")
        #expect(tla.contains("/\\ __SwiftTLATypeOKIsTree(tree)"), "\(tla)")
        #expect(tla.contains("""
            __SwiftTLATypeOKIsTree(__SwiftTLATypeOKValue) ==
                \\/ __SwiftTLATypeOKValue = [tag |-> "leaf"]
                \\/ /\\ DOMAIN __SwiftTLATypeOKValue = {"tag", "values"}
                   /\\ __SwiftTLATypeOKValue["tag"] = "node"
                   /\\ DOMAIN __SwiftTLATypeOKValue["values"] = {1, 2, 3}
            """), "\(tla)")
        // Each payload value is checked by its own type's predicate; the integer one only when integers are TLA+'s.
        #expect(tla.contains("/\\ (__SwiftTLATypeOKIsTree(__SwiftTLATypeOKValue[\"values\"][1]))"), "\(tla)")
        #expect(tla.contains("/\\ (__SwiftTLATypeOKIsTree(__SwiftTLATypeOKValue[\"values\"][3]))"), "\(tla)")
    }

    @Test("TypeOK declares nested payload predicates before their first use")
    func nestedVariantTypeOKDeclaresPayloadFirst() throws {
        typealias Model = NestedVariantTypeOKProbe
        var machine = try Model.Machine.makeMachine()
        #expect(machine.state.envelope == .empty)
        try machine.send(.store)
        #expect(machine.state.envelope == .nested(.number(1)))

        let tla = try compiledFixture(Model.self, in: Self.fixture).render().tlaBundle.root.tla
        let lines = tla.split(separator: "\n")
        let payloadDeclaration = try #require(lines.firstIndex {
            $0.hasPrefix("RECURSIVE ") && $0.contains("__SwiftTLATypeOKIsPayload(_)")
        })
        let envelope = try #require(lines.firstIndex { $0.hasPrefix("__SwiftTLATypeOKIsEnvelope(") })
        #expect(payloadDeclaration < envelope)
        #expect(tla.contains("__SwiftTLATypeOKIsPayload(__SwiftTLATypeOKValue[\"values\"][1])"))
    }

    /// Decision 3. Fails without the rule: `Tree.all` is not a domain the parser reads, and the model is rejected
    /// with the generic initialization message instead.
    @Test("a start chosen from every tree is rejected and asks for an explicit finite domain")
    func startFromEveryTreeIsRejected() throws {
        let source = """
            enum TreeStart {
                indirect enum Tree: Hashable, Sendable { case leaf; case node(Tree, Tree) }
                struct State { var tree: Tree }
                enum Action: String, CaseIterable, Sendable { case keep }
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
                        let state = State.initially(in: initialScope, tree: .oneOf(Tree.all))
                        Do(Action.keep) { state.tree.set(state.tree) }
                    }
                }
            }
            """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
        do {
            _ = try TLASpecVerifier.parseAndVerify(declaration)
            Issue.record("a start from every tree compiled")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.contains("Tree has no finite domain of all its values"), "\(diagnostic.message)")
            #expect(diagnostic.message.contains("explicit finite domain"), "\(diagnostic.message)")
        }
    }

    // MARK: - Recursive structs (not supported yet)

    /// A struct that holds itself through an array is not supported yet: `CompiledValueType.nominalRecord` expands a
    /// record's fields in place, so it has no back-reference. The expected export is written by hand; the known issue
    /// is the compiler's "recursive Swift record requires a finite nonrecursive field shape". When the struct is
    /// supported, this test fails until `withKnownIssue` is removed.
    @Test("a struct that holds an array of itself exports as a nested record with a RECURSIVE TypeOK predicate")
    func nestedNodeExport() throws {
        withKnownIssue("recursive structs are not supported yet") {
            let tla = try CompiledModel(source: RecursiveDataProbeSource.nestedNode,
                declarationNamed: RecursiveDataProbeSource.nestedNodeName).render().tlaBundle.root.tla
            #expect(tla.contains("root = [value |-> 0, children |-> <<>>]"), "\(tla)")
            #expect(tla.contains("RECURSIVE __SwiftTLATypeOKIsNode(_)"), "\(tla)")
        }
    }
}
