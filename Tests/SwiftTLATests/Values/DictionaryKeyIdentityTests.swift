import SwiftTLAGateCore
import Foundation
import Testing
import SwiftTLA
import SwiftTLAMacros
import SwiftTLACompiler

struct DictionaryKeyIdentityTests {
    @Test func aDictionaryUsedAsAKeyHasOrderIndependentFormalIdentity() {
        typealias Store = FormalDictionary<Int, Int>
        let original: Store = [1: 10, 2: 20]
        let reordered: Store = [2: 20, 1: 10]
        let changed: Store = [2: 20, 1: 11]
        let entries: FormalDictionary<Store, Int> = [original: 7]
        #expect(entries[reordered] == 7)
        #expect(entries[changed] == nil)
        #expect(FormalDictionary<Store, Int>(formalValue: entries.tlaValue) == entries)
    }

    @Test func generatedStateAndTransitionsPreserveEnumKeysAndValues() throws {
        var machine = try DictionaryKeyIdentityModel.Machine.makeMachine()
        let ordinary: [DictionaryKeyIdentityModel.Key: Int] = machine.state.values
        let aliased: DictionaryKeyIdentityModel.Links = machine.state.links
        #expect(ordinary == [.first: 1, .second: 2])
        #expect(aliased == [.first: .second, .second: .first])
        #expect(machine.state.labels == [.first: .first, .second: .second])

        let links = try #require(TLAStateProjection.Token(validating: "links"))
        let labels = try #require(TLAStateProjection.Token(validating: "labels"))
        let before = try machine.formalProjection(of: machine.snapshot)
        #expect(before.value(for: links) == .function([.int(1): .int(2), .int(2): .int(1)]))
        #expect(before.value(for: labels) == .function([.string("first"): .int(1), .string("second"): .int(2)]))

        let transitionBefore = machine.state
        try machine.step(.update)
        #expect(transitionBefore.values[.first] == 1)
        #expect(machine.state.values == [.first: 2, .second: 2])
        #expect(machine.state.labels == [.first: .second, .second: .second])
        #expect(machine.state.links == transitionBefore.links)
        let after = try machine.formalProjection(of: machine.snapshot)
        #expect(after.value(for: links) == before.value(for: links))
        #expect(after.value(for: labels) == .function([.string("first"): .int(2), .string("second"): .int(2)]))
    }

    @Test func authoredStateKeepsOrdinaryAndFormalDictionaryTypes() throws {
        typealias Model = AuthoredDictionaryKeyIdentityModel
        var machine = try Model.Machine.makeMachine()
        let before: Model.Values = machine.state.values
        #expect(before == [.first: 1, .second: 2])
        try machine.step(.update)
        let ordinary: Model.Values = machine.state.values
        let formal: FormalDictionary<Model.Key, Int> = machine.state.formal
        #expect(ordinary == [.first: 2, .second: 2])
        #expect(formal == [.first: 2, .second: 2])
    }

    @Test func snapshotsAndGraphDistinguishFormallyDifferentDictionaryKeys() throws {
        typealias Model = DictionarySnapshotIdentityModel
        let first = Model.Key(id: 1, group: false)
        let second = Model.Key(id: 2, group: false)
        let otherGroup = Model.Key(id: 3, group: true)
        let left = try Model.Machine.makeMachine(.init(values: [first: 7]))
        let right = try Model.Machine.makeMachine(.init(values: [second: 7]))
        // Model state compares formally, so Swift equality distinguishes the keys as the snapshot does.
        #expect(left.state.values != right.state.values)
        #expect(left.state.values.tlaValue != right.state.values.tlaValue)
        #expect(left.snapshot != right.snapshot)

        let original = try Model.Machine.makeMachine(.init(values: [first: 7, otherGroup: 7]))
        let reordered = try Model.Machine.makeMachine(.init(values: [otherGroup: 7, first: 7]))
        #expect(original.snapshot == reordered.snapshot)
        #expect(original.snapshot.hashValue == reordered.snapshot.hashValue)

        let expected = Set([left.snapshot, right.snapshot, original.snapshot])
        #expect(expected.count == 3)
        let graph = try CheckRequest<Model.Machine>("dictionaryStarts", checking: []).explore(maximumStates: 4)
        #expect(graph.initialStates == expected)
        #expect(Set(graph.transitions.keys) == expected)
        #expect(graph.transitions.allSatisfy { source, edges in
            edges.count == 1 && edges[0].action == .stay && edges[0].target == source
        })
    }

    // A struct model's `Action` is generated, so the fixture can no longer hold a sibling `Action.Key` with its own
    // witness.
    @Test func sourceExportAcceptsHarmlessOverloadsAndDistinctSiblingTypes() throws {
        let source = try dictionarySnapshotSource()
        _ = try CompiledModel(fixtureSource: source, declarationNamed: "DictionarySnapshotIdentityModel")
        let turn = try CheckedTurn(source: source, declaration: "DictionarySnapshotIdentityModel")
        #expect(try turn.action("stay") == "stay")
    }

    @Test(arguments: [
        "static func == (lhs: Self, rhs: Self) -> Bool { lhs.group == rhs.group }",
        "func hash(into hasher: inout Swift.Hasher) { hasher.combine(group) }",
        "typealias KeyHasher = Hasher; func hash(into hasher: inout KeyHasher) { hasher.combine(group) }"
    ])
    func sourceExportRejectsDictionaryKeyWitnesses(_ witness: String) throws {
        let anchor = "func hash(seed: Int) -> Int { seed }"
        let source = try dictionarySnapshotSource()
        try #require(source.components(separatedBy: anchor).count == 2)
        let changed = source.replacingOccurrences(of: anchor, with: witness)
        let result = Gate.check(source: changed, file: "DictionaryKeyIdentityFixtures.swift")
        #expect(result.diagnostics.contains { $0.message.contains("`Key` has a hand-written") })
        do {
            _ = try CompiledModel(fixtureSource: changed, declarationNamed: "DictionarySnapshotIdentityModel")
            Issue.record("Expected the dictionary key's custom identity witness to be rejected")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .customEqualityInModelState)
            #expect(diagnostic.path == "types.DictionarySnapshotIdentityModel.Key")
        }
    }

    private func dictionarySnapshotSource() throws -> String {
        let fixture = testSourceFile("DictionaryKeyIdentityFixtures.swift")
        return try String(contentsOf: fixture, encoding: .utf8)
    }

    @Test func authoredStringDictionaryKeysAreNFC() throws {
        typealias Model = AuthoredStringDictionaryModel
        let members = try generatedMemberSources(of: "AuthoredStringDictionaryModel", in: "DictionaryKeyIdentityFixtures.swift")
        let generated = members.values.joined(separator: "\n")
        #expect(!generated.contains("checkedProjection(") && !generated.contains("_nativeCheckedProjection("))
        #expect(!generated.contains("_NativeString"))
        #expect(!generated.contains("\\u{301}"))

        let original = try Model.Machine.makeMachine()
        var selected = original.state
        let authored: Model.Values = ["e\u{301}": 1, "spare": 9]
        selected.values = authored
        #expect(selected == original.state)
        let projection = try original.formalProjection(of: original.snapshot)
        let values = try #require(TLAStateProjection.Token(validating: "values"))
        #expect(projection.value(for: values) == .function([.string("é"): .int(1), .string("spare"): .int(9)]))
        let raw = Model.Machine._machineForRefinement(selected)
        #expect(try raw.formalProjection(of: raw.snapshot) == projection)

        var machine = try Model.Machine.makeMachine(selected)
        #expect(machine.snapshot == original.snapshot)
        try machine.step(.mark)
        try machine.step(.update)
        #expect(machine.state.values == ["é": 2, "spare": 9])
        try machine.step(.updateDecomposed)
        #expect(machine.state.values == ["é": 7, "spare": 9])
        #expect(machine.state.values.count == 2)
        try machine.step(.discardComposed)
        #expect(machine.state.values == ["spare": 9])
    }

    @Test func generatedEnumProjectionRejectsOtherRepresentations() {
        typealias Key = DictionaryKeyIdentityModel.Key
        typealias Label = DictionaryKeyIdentityModel.Label
        #expect(Key.finiteValues == [.first, .second])
        #expect(Key(formalValue: .int(1)) == .first)
        #expect(Key(formalValue: .int(3)) == nil)
        #expect(Key(formalValue: .string("first")) == nil)
        #expect(Label(formalValue: .string("first")) == .first)
        #expect(Label(formalValue: .string("unknown")) == nil)
        #expect(Label(formalValue: .int(1)) == nil)
    }
}

/// A process with one turn: `update` reads enum keys through an aliased dictionary, then the process finishes.
@TLAName("DictionaryKeyIdentity") @TLAModel
struct DictionaryKeyIdentityModel {
    enum Key: Int, CaseIterable { case first = 1, second = 2 }
    enum Label: String, CaseIterable { case first, second }

    typealias Links = [Key: Key]

    private(set) var values: [Key: Int] = [Key.first: 1, Key.second: 2]
    private(set) var links: Links = [Key.first: Key.second, Key.second: Key.first]
    private(set) var labels: [Label: Key] = [Label.first: Key.first, Label.second: Key.second]

    @TLAName("dictionaryKeyIdentity") @Process
    private static func run() async throws {
        try await update()
    }

    // The cases are qualified because `Key` and `Label` both have `first` and `second`.
    @Step private mutating func update() {
        values[Key.first] = values[links[Key.first]!]!
        labels[Label.first] = links[Key.first]!
    }
}
