import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum MathematicalIntegerDomainModel: Sendable {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Subsets(of: Int.all)) package let Values: Set<Int>
    }

    @_FixtureState struct State {
        var value: Int
        var copy: Int
        var sequence: [Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case increment
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MathematicalIntegerDomain") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                value: .oneOf(Int.all),
                copy: .value(State.initial(\.value) + 1),
                sequence: .oneOf(Sequences(of: config.Values)))

            Algorithm("mathematicalIntegerDomain", label: "MathematicalIntegerDomain") {

                Invariant("TypeOK") {
                    config.Values.isSubset(of: Int.all)
                        && Int.all.contains(state.value)
                        && Int.all.contains(state.copy)
                        && Sequences(of: Int.all).contains(state.sequence)
                }
                Do(Action.increment) { Assign(state.value, to: state.value + 1) }
            }
        }
    }
}
