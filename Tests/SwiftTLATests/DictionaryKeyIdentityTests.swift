import Foundation
import Testing
import SwiftTLA
import SwiftTLAMacros
import SwiftTLANativeCompiler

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

    @Test func functionalUpdatesPreserveDictionaryAndKeyTypes() {
        typealias Key = DictionaryKeyIdentityModel.Key
        let values: [Key: Int] = [.first: 1, .second: 2]
        let updated: Expr<[Key: Int]> = values.updating(Key.first, to: 9)
        #expect(updated.stateExpr == .except(values.stateExpr, Key.first.stateExpr, 9.stateExpr))
        let key = Expr(Key.second)
        let nested: Expr<[Key: Int]> = updated.updating(key, to: Expr(4))
        #expect(nested.stateExpr == .except(updated.stateExpr, key.stateExpr, 4.stateExpr))
        #expect(values == [.first: 1, .second: 2])
    }

    @Test func generatedStateAndTransitionsPreserveEnumKeysAndValues() throws {
        var machine = try DictionaryKeyIdentityModel.Machine.makeMachine()
        let ordinary: [DictionaryKeyIdentityModel.Key: Int] = machine.state.values
        let aliased: DictionaryKeyIdentityModel.Links = machine.state.links
        #expect(ordinary == [.first: 1, .second: 2])
        #expect(aliased == [.first: .second, .second: .first])
        #expect(machine.state.labels == [.first: .first, .second: .second])

        let transitionBefore = machine.state
        try machine.send(.update)
        #expect(transitionBefore.values[.first] == 1)
        #expect(machine.state.values == [.first: 2, .second: 2])
        #expect(machine.state.labels == [.first: .second, .second: .second])
        #expect(machine.state.links == transitionBefore.links)
    }

    @Test func authoredStateKeepsOrdinaryAndFormalDictionaryTypes() throws {
        typealias Model = AuthoredDictionaryKeyIdentityModel
        var machine = try Model.Machine.makeMachine()
        let before: Model.Values = machine.state.values
        #expect(before == [.first: 1, .second: 2])
        try machine.send(.update)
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
        #expect(Model.Action.Key(id: 1, group: false) == Model.Action.Key(id: 2, group: false))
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
        let graph = try Model.Machine.ValidationScenario.run("dictionaryStarts", checking: []).explore(maximumStates: 4)
        #expect(graph.initialStates == expected)
        #expect(Set(graph.transitions.keys) == expected)
        #expect(graph.transitions.allSatisfy { source, edges in
            edges.count == 1 && edges[0].action == .stay && edges[0].target == source
        })
    }

    @Test func sourceExportAcceptsHarmlessOverloadsAndDistinctSiblingTypes() throws {
        let model = try CompiledModel(source: dictionarySnapshotSource(), declarationNamed: "DictionarySnapshotIdentityModel")
        _ = try model.render()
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
        do {
            _ = try CompiledModel(source: changed, declarationNamed: "DictionarySnapshotIdentityModel")
            Issue.record("Expected the dictionary key's custom identity witness to be rejected")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .customEqualityInModelState)
            #expect(diagnostic.path == "types.DictionarySnapshotIdentityModel.Key")
        }
    }

    private func dictionarySnapshotSource() throws -> String {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("DictionaryKeyIdentityFixtures.swift")
        return try String(contentsOf: fixture, encoding: .utf8)
    }

    @Test func authoredStringDictionaryPreservesKeysAcrossStorage() throws {
        typealias Model = AuthoredStringDictionaryModel
        let members = try generatedMemberSources(of: "AuthoredStringDictionaryModel", in: "DictionaryKeyIdentityFixtures.swift")
        let generated = members.values.joined(separator: "\n")
        #expect(generated.contains("SwiftTLA._NativeMachineOperations.formalStringKeyedDictionary("))
        #expect(generated.contains("SwiftTLA._NativeMachineOperations.authoredStringKeyedDictionary("))
        #expect(!generated.contains("checkedProjection("))
        let materialized = try #require(members["formalProjection"])
        #expect(!materialized.contains("formalStringKeyedDictionary("))

        let original = try Model.Machine.makeMachine()
        var selected = original.state
        let authored: Model.Values = ["e\u{301}": 1, "spare": 9]
        selected.values = authored
        // This entry point keeps the authored key spelling instead of rebuilding the initializer.
        let raw = Model.Machine._machineForRefinement(selected)
        #expect(raw.state.values.keys.contains { $0.utf8.elementsEqual("e\u{301}".utf8) })
        let materializedProjection = try raw.formalProjection(of: raw.snapshot)
        let values = try #require(TLAStateProjection.Token(validating: "values"))
        #expect(materializedProjection.value(for: values) == .function([.string("é"): .int(1), .string("spare"): .int(9)]))
        var collector = _NativeProjectionCollector()
        #expect(try raw._visitFormalProjection(of: raw.snapshot, into: &collector))
        #expect(try collector.projection() == materializedProjection)
        var machine = try Model.Machine.makeMachine(selected)
        #expect(machine.snapshot == original.snapshot)
        #expect(try machine.formalProjection(of: machine.snapshot) == original.formalProjection(of: original.snapshot))
        try machine.send(.mark)
        #expect(machine.state.marked)
        #expect(machine.state.values == authored)
        try machine.send(.update)
        #expect(machine.state.values == ["é": 2, "spare": 9])

        let before = machine.snapshot
        #expect(throws: TLAStateProjectionDiagnostic.self) { try machine.send(.importRaw) }
        #expect(machine.snapshot == before)

        try machine.send(.discardComposed)
        #expect(machine.state.values == ["spare": 9])
        let withoutComposed = machine.snapshot
        #expect(throws: TLAStateProjectionDiagnostic.self) { try machine.send(.importRaw) }
        #expect(machine.snapshot == withoutComposed)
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

@TLAModel
private enum DictionaryKeyIdentityModel {
    enum Key: Int, CaseIterable { case first = 1, second = 2 }
    enum Label: String, CaseIterable { case first, second }

    typealias Links = [Key: Key]

    struct State {
        var values: [Key: Int]
        var links: Links
        var labels: [Label: Key]
    }

    enum Action: String, CaseIterable, Sendable {
        case update
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DictionaryKeyIdentity") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value([.first: 1, .second: 2]),
                links: .value([.first: .second, .second: .first]),
                labels: .value([.first: .first, .second: .second]))

            let dictionaryKeyIdentity = Algorithm(label: "DictionaryKeyIdentity") {
                Do(Action.update) {
                    Assign(state.values[.first], to: state.values[state.links.expr[.first]])
                    Assign(state.labels[.first], to: state.links[.first])
                    Stop()
                }
            }
            dictionaryKeyIdentity
        }
    }
}
