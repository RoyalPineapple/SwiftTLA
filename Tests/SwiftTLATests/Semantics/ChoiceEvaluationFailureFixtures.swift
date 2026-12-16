import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SingleCandidateDivisionFailureModel: Sendable {
    @_FixtureState struct State {
        var divisor: Int = 0
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SingleCandidateDivisionFailureModel") { state in
            Do(Action.pick) {
                Choose(0...0) { candidate in
                    Assign(state.result, to: 1.integerDivided(by: state.divisor))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum MixedCandidateDivisionFailureModel: Sendable {
    @_FixtureState struct State {
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "MixedCandidateDivisionFailureModel") { state in
            Do(Action.pick) {
                Choose(0...1) { candidate in
                    Assign(state.result, to: 1.integerDivided(by: candidate))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum EitherBranchDivisionFailureModel: Sendable {
    @_FixtureState struct State {
        var divisor: Int = 0
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "EitherBranchDivisionFailureModel") { state in
            Do(Action.pick) {
                Either {
                    Assign(state.result, to: 1.integerDivided(by: state.divisor))
                } or: {
                    Assign(state.result, to: 1)
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum EitherDistinctFailuresModel: Sendable {
    @_FixtureState struct State {
        var divisor: Int = 0
        var modulus: Int = -1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "EitherDistinctFailuresModel") { state in
            Do(Action.pick) {
                Either {
                    Assign(state.result, to: 1.integerDivided(by: state.divisor))
                } or: {
                    Assign(state.result, to: 1.modulo(state.modulus))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum EitherChoiceAfterDivisionFailureModel: Sendable {
    @_FixtureState struct State {
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "EitherChoiceAfterDivisionFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.pick) {
                Either {
                    Assign(state.result, to: 1.integerDivided(by: state.divisor))
                } or: {
                    Assign(state.result, to: Select(from: Set<Int>([1])) { _ in false })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum CandidateChoiceFailureModel: Sendable {
    @_FixtureState struct State {
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CandidateChoiceFailureModel") { state in
            Do(Action.pick) {
                Choose(0...1) { candidate in
                    Assign(state.result, to: Select(from: Set<Int>([1])) { selected in
                        selected.expr == candidate
                    })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum OrderedCandidateFailuresModel: Sendable {
    @_FixtureState struct State {
        var modulus: Int = -1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedCandidateFailuresModel") { state in
            Do(Action.pick) {
                Choose(0...1) { candidate in
                    Assign(state.result, to: If(candidate == 0,
                        then: 1.integerDivided(by: candidate),
                        else: 1.modulo(state.modulus)))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum OrderedEnumCandidateFailuresModel: Sendable {
    enum Candidate: String, CaseIterable, FiniteTLAValueDomain {
        case zed, alpha
        static var defaultValue: Self { .zed }
        static let finiteValues = allCases
    }

    @_FixtureState struct State {
        var divisor: Int = 0
        var modulus: Int = -1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedEnumCandidateFailuresModel") { state in
            Do(Action.pick) {
                Choose(Candidate.all) { candidate in
                    Assign(state.result, to: If(candidate == Candidate.alpha,
                        then: 1.modulo(state.divisor),
                        else: 1.modulo(state.modulus)))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ParameterizedStringCandidateFailuresModel: Sendable {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Set<String>>([Set<String>(["alpha", "zed"]), Set<String>(["zed"])])) package let members: Set<String>
    }

    @_FixtureState struct State {
        var divisor: Int = 0
        var modulus: Int = -1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ParameterizedStringCandidateFailuresModel") { state, config in
            Do(Action.pick) {
                With(config.members) { candidate in
                    Assign(state.result, to: If(candidate == "alpha",
                        then: 1.integerDivided(by: state.divisor),
                        else: 1.modulo(state.modulus)))
                }
            }
            Validation("bothFail", label: "Both fail") {
                Bind(config.members, to: Set<String>(["alpha", "zed"]))
            }
            Validation("laterFailure", label: "Later failure") {
                Bind(config.members, to: Set<String>(["zed"]))
            }
        }
    }
}

@TLAModel(.fixture)
enum ParameterizedModelValueCandidateFailuresModel: Sendable {
    enum Member: CaseIterable {
        @TLAName("z") case zed
        @TLAName("a") case alpha
    }
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Set<Member>>([[.alpha, .zed], [.zed]])) let members: Set<Member>
    }
    @_FixtureState struct State {
        var divisor = 0
        var modulus = -1
        var result = 0
    }
    enum Action: String, CaseIterable, Sendable { case pick }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ParameterizedModelValueCandidateFailuresModel") { state, config in
            Do(Action.pick) {
                With(config.members) { candidate in
                    Assign(state.result, to: If(candidate == Member.alpha,
                        then: 1.integerDivided(by: state.divisor),
                        else: 1.modulo(state.modulus)))
                }
            }
            Validation("bothFail", label: "Both fail") {
                Bind(config.members, to: Set<Member>([.alpha, .zed]))
            }
            Validation("laterFailure", label: "Later failure") {
                Bind(config.members, to: Set<Member>([.zed]))
            }
        }
    }
}

@TLAModel(.fixture)
enum ParameterDerivedDictionaryKeyFailuresModel: Sendable {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<[[String: Int]]>([[["zed": 1, "alpha": 2]]])) package let tables: [[String: Int]]
    }

    @_FixtureState struct State {
        var divisor: Int = 0
        var modulus: Int = -1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ParameterDerivedDictionaryKeyFailuresModel") { state, config in
            Do(Action.pick) {
                With(config.tables[1].keys) { candidate in
                    Assign(state.result, to: If(candidate == "alpha",
                        then: 1.integerDivided(by: state.divisor),
                        else: 1.modulo(state.modulus)))
                }
            }
            Validation("configured") {
                Bind(config.tables, to: [["zed": 1, "alpha": 2]])
            }
        }
    }
}

@TLAModel(.fixture)
enum CoordinateCandidateFailuresModel: Sendable {
    @_FixtureState struct State {
        var coordinates: Set<Pair<Int, Int>>
        var divisor: Int = 0
        var modulus: Int = -1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CoordinateCandidateFailuresModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                coordinates: .value(Set<Pair<Int, Int>>([
                Pair(first: 0, second: -5), Pair(first: -1, second: 4), Pair(first: -1, second: 3)
            ])))

            Do(Action.pick) {
                With(state.coordinates) { point in
                    state.result.set(If(point.first() == -1 && point.second() == 3,
                        then: 1.integerDivided(by: state.divisor), else: 1.modulo(state.modulus)))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum StateDependentStringCandidateFailuresModel: Sendable {
    @_FixtureState struct State {
        var members: Set<FormalString>
        var replacement: Set<FormalString>
        var divisor: Int = 0
        var modulus: Int = -1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case replace
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "StateDependentStringCandidateFailuresModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                members: .value(Set<FormalString>(["alpha", "zed"])),
                replacement: .value(Set<FormalString>(["zed", "é"])))

            Do(Action.replace) {
                Assign(state.members, to: state.replacement)
            }
            Do(Action.pick) {
                With(state.members) { candidate in
                    Assign(state.result, to: If(candidate == "alpha" || candidate == "é",
                        then: 1.integerDivided(by: state.divisor),
                        else: 1.modulo(state.modulus)))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum BoundBodyChoiceFailureModel: Sendable {
    @_FixtureState struct State {
        var source: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BoundBodyChoiceFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                source: .oneOf(IntRange(0, through: 1)))

            Do(Action.pick) {
                Let(state.source) { bound in
                    Assign(state.result, to: Select(from: Set<Int>([1])) { selected in
                        selected.expr == bound.expr
                    })
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ConditionalChoiceThenModuloFailureModel: Sendable {
    @_FixtureState struct State {
        var selector: Int
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConditionalChoiceThenModuloFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                selector: .oneOf(IntRange(0, through: 1)),
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.compute) {
                If(Select(from: Set<Bool>([true])) { _ in state.selector == 1 }) {
                    Assign(state.result, to: 1.modulo(state.divisor))
                } else: {
                    Assign(state.result, to: 2)
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ExpressionConditionalFailureModel: Sendable {
    @_FixtureState struct State {
        var mode: Int
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ExpressionConditionalFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                mode: .oneOf(IntRange(0, through: 1)),
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.compute) {
                Assign(state.result, to: If(state.mode == 1,
                    then: Select(from: Set<Int>([1])) { _ in false },
                    else: 1.modulo(state.divisor)))
            }
        }
    }
}

@TLAModel(.fixture)
enum ShortCircuitFailureModel: Sendable {
    @_FixtureState struct State {
        var enabled: Bool
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case conjunction
        case disjunction
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ShortCircuitFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                enabled: .oneOf(SetExpr<Bool>.literal(false, true)),
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.conjunction) {
                Guard(state.enabled && (1.modulo(state.divisor) == 0))
                Assign(state.result, to: 1)
            }
            Do(Action.disjunction) {
                Guard(state.enabled || (1.modulo(state.divisor) == 0))
                Assign(state.result, to: 2)
            }
        }
    }
}

@TLAModel(.fixture)
enum NestedShortCircuitFailureModel: Sendable {
    @_FixtureState struct State {
        var enabled: Bool
        var ready: Bool
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NestedShortCircuitFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                enabled: .oneOf(SetExpr<Bool>.literal(false, true)),
                ready: .oneOf(SetExpr<Bool>.literal(false, true)),
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.advance) {
                Guard(state.enabled && (state.ready || (1.modulo(state.divisor) == 0)))
                Assign(state.result, to: 1)
            }
        }
    }
}

@TLAModel(.fixture)
enum ConditionalShortCircuitFailureModel: Sendable {
    @_FixtureState struct State {
        var enabled: Bool
        var ready: Bool
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConditionalShortCircuitFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                enabled: .oneOf(SetExpr<Bool>.literal(false, true)),
                ready: .oneOf(SetExpr<Bool>.literal(false, true)),
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.advance) {
                Guard(state.enabled && If(state.ready, then: true, else: 1.modulo(state.divisor) == 0))
                Assign(state.result, to: 1)
            }
        }
    }
}

@TLAModel(.fixture)
enum BranchingBooleanFailureModel: Sendable {
    @_FixtureState struct State {
        var enabled: Bool
        var ready: Bool
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BranchingBooleanFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                enabled: .oneOf(SetExpr<Bool>.literal(false, true)),
                ready: .oneOf(SetExpr<Bool>.literal(false, true)),
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.advance) {
                Guard(If(state.enabled, then: state.ready && (1.modulo(state.divisor) == 0),
                    else: !(state.ready && true)))
                Assign(state.result, to: 1)
            }
        }
    }
}

@TLAModel(.fixture)
enum ConditionalBooleanAssignmentModel: Sendable {
    @_FixtureState struct State {
        var enabled: Bool
        var ready: Bool
        var divisor: Int
        var result: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConditionalBooleanAssignmentModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                enabled: .oneOf(SetExpr<Bool>.literal(false, true)),
                ready: .oneOf(SetExpr<Bool>.literal(false, true)),
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.advance) {
                Assign(state.result,
                    to: If(state.enabled, then: state.ready && (1.modulo(state.divisor) == 0), else: !state.ready))
            }
        }
    }
}

@TLAModel(.fixture)
enum BoundConditionalBodyFailureModel: Sendable {
    @_FixtureState struct State {
        var mode: Int
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BoundConditionalBodyFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                mode: .oneOf(IntRange(0, through: 1)),
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.compute) {
                Let(If(state.mode == 1,
                    then: Select(from: Set<Int>([1])) { _ in false },
                    else: 1)) { bound in
                    Assign(state.result, to: bound.expr.modulo(state.divisor))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ConjunctiveAlternativeFailureModel: Sendable {
    @_FixtureState struct State {
        var divisor: Int = 0
        var selected: Int = -1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConjunctiveAlternativeFailureModel") { state in
            Do(Action.pick) {
                Either {
                    Assign(state.selected, to: 0)
                } or: {
                    Assign(state.selected, to: 1)
                }
                Either {
                    Assign(state.result, to: 1.integerDivided(by: state.divisor))
                } or: {
                    Assign(state.result, to: 1)
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum UndefinedChoiceDomainModel: Sendable {
    @_FixtureState struct State {
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "UndefinedChoiceDomainModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                divisor: .oneOf(IntRange(0, through: 1)))

            Do(Action.pick) {
                With(SetExpr<Int>.literal(1.integerDivided(by: state.divisor))) { candidate in
                    Assign(state.result, to: candidate)
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum RecordCandidateFailuresModel: Sendable {
    struct Reply: Hashable, Sendable {
        let z: Int
        let a: Int
    }

    struct StopMessage: Hashable, Sendable {
        let m: Int
    }

    @_FixtureState struct State {
        var messages: FormalSet<OneOf<StopMessage, Reply>>
        var divisor: Int = 0
        var modulus: Int = -1
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RecordCandidateFailures") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                messages: .value(FormalSet<OneOf<StopMessage, Reply>>([
                    OneOf<StopMessage, Reply>.first(StopMessage(m: -99)),
                    OneOf<StopMessage, Reply>.second(Reply(z: -2, a: 1)),
                    OneOf<StopMessage, Reply>.second(Reply(z: 2, a: 0)),
                    OneOf<StopMessage, Reply>.second(Reply(z: 1, a: 0))
                ])))

            Do(Action.pick) {
                With(state.messages) { message in
                    let first = message.recordFields.contains("a")
                        && message.assuming(Reply.self).a == 0 && message.assuming(Reply.self).z == 1
                    state.value.set(If(first, then: 1.integerDivided(by: state.divisor), else: 1.modulo(state.modulus)))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum SendCandidateOrderModel: Sendable {
    @_FixtureState struct State {
        var result: Int = -1
    }

    enum Action: String, CaseIterable, Sendable {
        case lateFailure
        case duplicate
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SendCandidateOrderModel") { state in
            Do(Action.lateFailure) {
                Choose(0...2) { candidate in
                    Assign(state.result, to: 2.integerDivided(by: 2 - candidate))
                }
            }
            Do(Action.duplicate) {
                Choose(0...2) { _ in
                    Assign(state.result, to: 7)
                }
            }
        }
    }
}
