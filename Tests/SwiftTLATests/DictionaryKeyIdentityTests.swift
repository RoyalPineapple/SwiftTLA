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
