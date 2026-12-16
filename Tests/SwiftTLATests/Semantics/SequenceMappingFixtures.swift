import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
struct SequenceMappingFixture: Sendable {
    static var spec: TLASpec {
        #spec("SequenceMappingFixture") {
            Assume(SequenceMapping(length: 3) { index in index.expr * 2 } == [2, 4, 6])
            Validation("mapped") {}.checkingDeadlock(false)
        }
    }
}

/// Initial arrays built by `SequenceMapping` over a configured length, and one step that reads them.
@TLAModel(.fixture)
enum ConfiguredSequenceMapping {
    @_FixtureConfiguration struct Configuration: Sendable {
        let length: Int
        let scale: Int
    }

    @_FixtureState struct State {
        var scaled: [Int]
        var even: [Bool]
        var total: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case measure
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ConfiguredSequenceMapping") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                scaled: .value(SequenceMapping(length: config.length) { index in index.expr * config.scale }),
                even: .value(SequenceMapping(length: config.length) { index in index.expr % 2 == 0 }))

            Algorithm("ConfiguredSequenceMapping") {
                Do(Action.measure) {
                    state.total.set(state.scaled.count)
                }
            }
        }
    }
}
