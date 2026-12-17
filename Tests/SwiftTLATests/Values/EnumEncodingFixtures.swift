import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum EncodedEnumDomain {
    enum Datum: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case first = "d1", second = "d2", text = "e\u{301}"
        static var defaultValue: Self { .first }
        static let finiteValues = allCases
        var tlaValue: TLAValue {
            switch self {
            case .first, .second: .constant(rawValue)
            case .text: .string(rawValue)
            }
        }
    }

    @_FixtureConfiguration struct Configuration {
        @TLADomain(SetExpr<Datum>.literal(Datum.first, Datum.second)) package let nominal: Datum
    }

    @_FixtureState struct State {
        var chosen: Int
        var value: Datum
        var rawText: String
        var texts: Set<String>
    }

    enum Action: Hashable, Sendable {
        case select(next: Datum)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "EncodedEnumDomain") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                chosen: .oneOf(RandomSubset(upTo: 1, from: SetExpr<Int>.literal(7))),
                value: .oneOf(Datum.all),
                rawText: .value(Expr(Datum.text).assuming(String.self)),
                texts: .value(SetExpr<String>.literal(Expr(Datum.text).assuming(String.self), Expr<String>("é")).assuming(Set<String>.self)))
            Extends(.randomization)

            Do(Action.Label.select, over: Datum.all) { next in
                Assign(state.value, to: next)
                Assign(state.chosen, to: state.chosen)
                Assign(state.rawText, to: If(next == Datum.text, then: next.assuming(String.self),
                    else: Expr(Datum.text).assuming(String.self)))
                Assign(state.texts, to: state.texts.union(SetExpr<String>.literal(state.rawText)))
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
            // A machine string is NFC: the decomposed tag text and "é" are one value.
            Invariant("RawTextPreserved") {
                Dictionary<String, Int>.mapping(over: state.texts) { _ in 1 }.keys.cardinality == 1
                    && state.texts.cardinality == 1 && state.rawText == "é"
            }
            Validation("all", label: "All") {
                Bind(config.nominal, to: Datum.first)
            }
        }
    }
}
