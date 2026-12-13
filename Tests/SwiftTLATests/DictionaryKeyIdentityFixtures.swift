import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum AuthoredDictionaryKeyIdentityModel {
    enum Key: Int, CaseIterable, FormalCollectionElement { case first = 1, second = 2 }
    typealias Values = FormalDictionary<Key, Int>

    struct State {
        var values: Values = [.first: 1, .second: 2]
        var formal: FormalDictionary<Key, Int> = [.first: 1, .second: 2]
    }

    enum Action: String, CaseIterable, Sendable { case update }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.update) {
                Assign(state.values[.first], to: state.values[.second])
                Assign(state.formal[.first], to: state.formal[.second])
            }
        }
    }
}

@TLAModel
enum DictionarySnapshotIdentityModel {
    struct Key: Hashable, FormalCollectionElement {
        let id: Int
        let group: Bool

        func hash(seed: Int) -> Int { seed }
        func hash(into seed: Int) -> Int { seed }
        func hash(into keys: inout [Self]) { keys.append(self) }
        static func == (lhs: Self, rhs: [Self]) -> Bool { rhs.contains { $0.id == lhs.id } }
    }

    struct State { var values: [Key: Int] }

    enum Action: String, CaseIterable, Sendable {
        case stay

        struct Key: Hashable {
            let id: Int
            let group: Bool

            static func == (lhs: Self, rhs: Self) -> Bool { lhs.group == rhs.group }
            func hash(into hasher: inout Hasher) { hasher.combine(group) }
        }
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, initially: .init(values: .oneOf(SetExpr<[Key: Int]>.literal(
            Dictionary<Key, Int>.mapping(over: SetExpr<Key>.literal(Key(id: 1, group: false))) { _ in 7 },
            Dictionary<Key, Int>.mapping(over: SetExpr<Key>.literal(Key(id: 2, group: false))) { _ in 7 },
            Dictionary<Key, Int>.mapping(over: SetExpr<Key>.literal(Key(id: 1, group: false), Key(id: 3, group: true))) { _ in 7 }
        )))) { state in
            Do(Action.stay) { Assign(state.values, to: state.values) }
        }
    }
}

@TLAModel
enum AuthoredStringDictionaryModel {
    typealias Text = Swift.String
    typealias Values = [Text: Int]

    enum Raw: String, CaseIterable, FiniteTLAValueDomain {
        case decomposed = "e\u{301}"
        static var defaultValue: Self { .decomposed }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .string(rawValue) }
    }

    struct State {
        var values: Values
        var raw: FormalString
        var marked = false
    }

    enum Action: String, CaseIterable, Sendable { case update, mark, discardComposed, importRaw }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope, values: .value(["é": 1, "spare": 9]),
                                        raw: .value(Expr(Raw.decomposed).assuming(FormalString.self)))
            Do(Action.update) { Assign(state.values["é"], to: 2) }
            Do(Action.mark) { Assign(state.marked, to: true) }
            Do(Action.discardComposed) { Assign(state.values, to: state.values.removingValue(forKey: "é")) }
            Do(Action.importRaw) {
                Assign(state.values, to: state.values.updatingValue(7, forKey: state.raw.assuming(Text.self)))
            }
        }
    }
}
