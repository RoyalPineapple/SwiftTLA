import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum EncodedEnumDomain {
    enum Datum: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case first = "d1", second = "d2", text = "e\u{301}"
        static func == (lhs: Self, rhs: Self) -> Bool { true }
        func hash(into hasher: inout Hasher) { hasher.combine(0) }
        static var defaultValue: Self { .first }
        static let finiteValues = allCases
        var tlaValue: TLAValue {
            switch self {
            case .first, .second: .constant(rawValue)
            case .text: .string(rawValue)
            }
        }
    }

    struct Configuration {
        @TLADomain(SetExpr<Datum>.literal(Datum.first, Datum.second)) package let nominal: Datum
    }

    struct State {
        var chosen: Int
        var value: Datum
        var rawText: FormalString
        var texts: Set<FormalString>
    }

    enum Action: Hashable, Sendable {
        case select(next: Datum)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "EncodedEnumDomain") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                chosen: .oneOf(RandomSubset(upTo: 1, from: SetExpr<Int>.literal(7))),
                value: .oneOf(Datum.all),
                rawText: .value(Expr(Datum.text).assuming(FormalString.self)),
                texts: .value(SetExpr<FormalString>.literal(
                Expr(Datum.text).assuming(FormalString.self), Expr<FormalString>("é")).assuming(Set<FormalString>.self)))
            Extends(.randomization)

            Do(Action.Label.select, over: Datum.all) { next in
                Assign(state.value, to: next)
                Assign(state.chosen, to: state.chosen)
                Assign(state.rawText, to: If(next == Datum.text, then: next.assuming(FormalString.self),
                    else: Expr(Datum.text).assuming(FormalString.self)))
                Assign(state.texts, to: state.texts.union(SetExpr<FormalString>.literal(state.rawText)))
            }
            Invariant("DistinctTags") {
                If(state.value == Datum.first,
                    then: state.value != Datum.second && state.value != Datum.text,
                    else: If(state.value == Datum.second,
                        then: state.value != Datum.first && state.value != Datum.text,
                        else: state.value == Datum.text && state.value != Datum.first && state.value != Datum.second))
            }
            Invariant("ParameterMember") { config.nominal == Datum.first || config.nominal == Datum.second }
            Invariant("RawValueSpelling") {
                state.value.rawValue == If(state.value == Datum.first, then: "d1", else: If(state.value == Datum.second, then: "d2", else: "é"))
            }
            Invariant("RawTextPreserved") {
                Dictionary<FormalString, Int>.mapping(over: state.texts) { _ in 1 }.keys.cardinality == 2
                    && state.texts.cardinality == 2 && state.rawText != "é"
            }
            SwiftTLA.Validation("all", label: "All") {
                Bind(config.nominal, to: Datum.first)
            }
        }
    }
}
