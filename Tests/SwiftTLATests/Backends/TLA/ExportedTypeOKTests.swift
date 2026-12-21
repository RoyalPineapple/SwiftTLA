import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import UpstreamParity
@testable import SwiftTLA

/// TypeOK covers each stored value even when no authored invariant mentions it.
@Suite("The export states the types of the state variables as an invariant")
struct ExportedTypeOKTests {
    @Test("The declared Swift types determine membership for primitives, enumerations, collections, records and tuples")
    func predicateForEachType() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Shapes {
                enum Node: String, CaseIterable, FiniteTLAValueDomain {
                    case a, b
                    static let finiteValues = allCases
                }
                enum Choice: Int, CaseIterable, FiniteTLAValueDomain {
                    case two = 2, ten = 10
                    static let finiteValues = allCases
                }
                struct Note { let count: Int; let label: String }
                struct Flags { let items: [Bool] }
                private(set) var signed: Int = 0
                private(set) var boolean = true
                private(set) var text = "x"
                private(set) var node: Node = .a
                private(set) var choice: Choice = .two
                private(set) var numbers: Set<Int> = []
                private(set) var flags: [Bool] = []
                private(set) var nodes: [Node] = []
                private(set) var labels: [Node: Set<String>] = [:]
                private(set) var note: Note = Note(count: 0, label: "x")
                private(set) var record: Flags = Flags(items: [])
                private(set) var pair: Pair<Bool, Node> = Pair(first: true, second: .a)
                private(set) var nested: Pair<[Bool], Bool> = Pair(first: [], second: true)
                @Action mutating func stay() {}
            }
            """, declaration: "Shapes")
        let typeOK = try turn.definition("TypeOK")
        let binder = try #require(typeOK.firstMatch(of: #/\\A (key[0-9]*) \\in DOMAIN labels /#)).1
        let expected = #"""
            /\ signed \in Int
                /\ boolean \in BOOLEAN
                /\ text \in STRING
                /\ node \in {"a", "b"}
                /\ choice \in {2, 10}
                /\ numbers \in SUBSET Int
                /\ flags \in Seq(BOOLEAN)
                /\ nodes \in Seq({"a", "b"})
                /\ \A \#(binder) \in DOMAIN labels : \#(binder) \in {"a", "b"} /\ labels[\#(binder)] \in SUBSET STRING
                /\ note \in [count: Int, label: STRING]
                /\ record \in [items: Seq(BOOLEAN)]
                /\ Len(pair) = 2 /\ pair[1] \in BOOLEAN /\ pair[2] \in {"a", "b"}
                /\ Len(nested) = 2 /\ nested[1] \in Seq(BOOLEAN) /\ nested[2] \in BOOLEAN
            """#
        func clauses(_ text: String) -> [Substring] {
            text.split(separator: "\n").map { $0.drop(while: { $0.isWhitespace }) }
        }
        #expect(clauses(typeOK) == clauses(expected))
    }

    @Test("An unknown, unbound or unrepresentable type cannot silently lose its TypeOK conjunct",
        arguments: ["ModelValue", "Missing", "Any", "Set<ModelValue>", "[ModelValue: ModelValue]", "OneOf<Int, String>"])
    func rejectsUnresolvedTypes(_ type: String) {
        let result = Gate.check(source: """
            @TLAModel struct Unresolved {
                let initial: \(type)
                private(set) var value: \(type)
                init(initial: \(type)) { self.initial = initial; value = initial }
            }
            """, file: "Unresolved.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test("TypeOK checks each configured Int64 word and the sequence holding it")
    func configuredIntegers() throws {
        let source = """
            @TLAModel struct Wide {
                enum Choice: Int, CaseIterable, FiniteTLAValueDomain {
                    case one = 1, two = 2
                    static let finiteValues = allCases
                }
                private(set) var signed = 9223372036854775807
                private(set) var choice: Choice = .one
                private(set) var values: [Int] = [1]
                @Action mutating func stay() {}
            }
            """
        let exported = try checkedModel(source: source, declaration: "Wide").exported()
        #expect(exported.tla.contains("__SwiftIntInRange(signed)"))
        #expect(exported.tla.contains(#"choice \in {<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 2>>}"#))
        #expect(exported.tla.contains("DOMAIN values = 1..Len(values)"))
        #expect(exported.tla.contains(#"\A position \in DOMAIN values : __SwiftIntInRange(values[position])"#))
        #expect(!exported.tla.contains("Seq(Int)"))
    }

    @Test("The export checks each stored record, dictionary and enumeration")
    func authoredStorageTypeOK() throws {
        let turn = try CheckedTurn(machine: AuthoredStorageModel.Machine.self, in: "AuthoredStorageFixtures.swift")
        let ordinary = try turn.checked.exported()
        #expect(ordinary.tla.contains(#"""
            TypeOK ==
                /\ note \in [label: STRING, count: Int]
                /\ \A key \in DOMAIN counts : key \in Int /\ counts[key] \in Int
                /\ \A key2 \in DOMAIN links : key2 \in {"a", "b"} /\ links[key2] \in SUBSET {"a", "b"}
            """#))
        #expect(turn.bundle.cfg.contains("INVARIANT TypeOK"))
        #expect(turn.exported.checks.invariants.contains { $0.text == "TypeOK" })
    }

    @Test("TypeOK of a model generic over its keys states membership in the key set")
    func keyedVisitTypeOK() throws {
        let request = CheckRequest<KeyedVisit<SwiftTLA.ModelValue>.Machine>(
            "type", configuration: .init(keys: Set(SwiftTLA.ModelValue.first(3))), checking: [], deadlock: nil)
        let module = try checkedScenario(request, in: "KeyTypeParameterFixtures.swift").tlaBundle
        #expect(module.tla.contains(#"""
            TypeOK ==
                /\ seen \in SUBSET Key
                /\ last \in Seq(Key)
            """#), "\(module.tla)")
        #expect(module.tla.contains("Sequences"))
        #expect(!module.tla.contains("INSTANCE"), "\(module.tla)")
    }

    @Test("Every scenario selects TypeOK, including one that selects no other check")
    func everyScenarioSelectsTypeOK() throws {
        let scenario = CheckRequest<KeyedVisit<SwiftTLA.ModelValue>.Machine>(
            "none", configuration: .init(keys: Set(SwiftTLA.ModelValue.first(2))), checking: [], deadlock: nil)
        let rendered = try checkedScenario(scenario, in: "KeyTypeParameterFixtures.swift")
        #expect(rendered.tlaBundle.cfg.contains("INVARIANT TypeOK"), "\(rendered.tlaBundle.cfg)")
        let selected = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        #expect(selected.cfg.contains("INVARIANT TypeOK"), "\(selected.cfg)")
    }
}
