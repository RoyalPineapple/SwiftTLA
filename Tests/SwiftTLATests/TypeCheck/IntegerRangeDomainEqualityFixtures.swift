import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum IntegerRangeDomainEqualityModel: Sendable {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>(), Set<Int>([1, 2]), Set<Int>([1, 3])])) package let members: Set<Int>
        @TLADomain(IntRange(-1, through: 3)) package let lower: Int
        @TLADomain(IntRange(0, through: 3)) package let upper: Int
    }

    @_FixtureState struct State {
        var values: [Int: Int]
        var result: Bool = false
        var zero: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case check
        case reversed
        case large
        case domainBeforeKeys
        case keysBeforeDomain
        case domainFirstFailure
        case rangeFirstFailure
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "IntegerRangeDomainEqualityModel") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                values: .value(Dictionary<Int, Int>.mapping(over: config.members) { _ in 0 }))

            let invalidDomain = Dictionary<Int, Int>.mapping(over: IntRange(0, through: 1 / state.zero)) { _ in 0 }.keys

            Do(Action.check) {
                Assign(state.result, to: state.values.keys == IntRange(config.lower, through: config.upper))
            }
            Do(Action.reversed) {
                Assign(state.result, to: IntRange(config.lower, through: config.upper) == state.values.keys)
            }
            Do(Action.large) {
                Assign(state.result, to: state.values.keys == IntRange(0, through: 9_223_372_036_854_775_807))
            }
            let invalidKeys = Set<Int>([]).inserting((9_223_372_036_854_775_807 + state.zero) + 1)
            Do(Action.domainBeforeKeys) {
                Assign(state.result, to: invalidDomain == invalidKeys)
            }
            Do(Action.keysBeforeDomain) {
                Assign(state.result, to: invalidKeys == invalidDomain)
            }
            Do(Action.domainFirstFailure) {
                Assign(state.result, to: invalidDomain == IntRange(0, through: 9_223_372_036_854_775_807))
            }
            Do(Action.rangeFirstFailure) {
                Assign(state.result, to: IntRange(0, through: 9_223_372_036_854_775_807) == invalidDomain)
            }
        }
    }
}
