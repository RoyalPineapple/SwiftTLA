import Testing
import SwiftTLA
import SwiftTLAMacros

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
        var machine = try DictionaryKeyIdentityModel.makeMachine()
        #expect(machine.state.values == [.first: 1, .second: 2])
        #expect(machine.state.links == [.first: .second, .second: .first])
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

    @Test func snapshotsAndGraphDistinguishFormallyDifferentSwiftEqualDictionaryKeys() throws {
        typealias Model = DictionarySnapshotIdentityModel
        let first = Model.Key(id: 1, group: false)
        let second = Model.Key(id: 2, group: false)
        let otherGroup = Model.Key(id: 3, group: true)
        let left = try Model.Machine.makeMachine(.init(values: [first: 7]))
        let right = try Model.Machine.makeMachine(.init(values: [second: 7]))
        try #require(left.state.values == right.state.values)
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
private struct DictionaryKeyIdentityModel {
    enum Key: Int, CaseIterable { case first = 1, second = 2 }
    enum Label: String, CaseIterable { case first, second }
    private enum Step: String, CaseIterable { case update }
    typealias Links = [Key: Key]

    static var spec: TLASpec {
        #spec("DictionaryKeyIdentity") { scope in
            let values: SharedVariable<[Key: Int]> = scope.sharedVar(initial: [.first: 1, .second: 2])
            let links: SharedVariable<Links> = scope.sharedVar(initial: [.first: .second, .second: .first])
            let labels: SharedVariable<[Label: Key]> = scope.sharedVar(initial: [.first: .first, .second: .second])
            let dictionaryKeyIdentity = Algorithm(label: "DictionaryKeyIdentity") {
                Do(Step.update) {
                    Assign(values[.first], to: values[links.expr[.first]])
                    Assign(labels[.first], to: links[.first])
                    Stop()
                }
            }
            dictionaryKeyIdentity
        }
    }
}
