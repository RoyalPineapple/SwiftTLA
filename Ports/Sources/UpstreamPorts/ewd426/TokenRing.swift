// Node zero creates a new token value and the other nodes copy their predecessor’s value.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd426/TokenRing.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TokenRingModel {
    package struct Configuration: Sendable {
        @TLAName("N") package let nodeCount: Int
        @TLAName("M") package let counterModulus: Int
    }

    package struct State {
        @TLAName("c") package var counters: [Int: Int]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("CreateToken") case createToken
        @TLAName("PassToken") case passToken(i: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "TokenRing") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals, .finiteSets)
            Assume(config.nodeCount > 0)
            Assume(config.counterModulus > 0)
            Assume(config.nodeCount <= config.counterModulus + 1)

            let nodes = 0..<config.nodeCount
            let values = 0..<config.counterModulus
            let state = State.initially(in: scope, counters: .oneOf(Functions(from: nodes, to: values)))

            let createToken = Do(Action.Label.createToken, when: state.counters[0] == state.counters[config.nodeCount - 1]) {
                state.counters[0].set((state.counters[config.nodeCount - 1] + 1).modulo(config.counterModulus))
            }
            let passToken = Do(Action.Label.passToken, over: 1..<config.nodeCount) { i in
                Guard(state.counters[i] != state.counters[i - 1])
                state.counters[i].set(state.counters[i - 1])
            }
            WeakFairness(anyOf: [createToken, passToken])

            Invariant("TypeOK") { Functions(from: nodes, to: values).contains(state.counters) }
            let uniqueToken = IntRange(0, through: config.nodeCount).contains { split in
                (0..<split).allSatisfy { i in state.counters[i] == state.counters[0] }
                    && (split..<config.nodeCount).allSatisfy { i in state.counters[i] == (state.counters[0] - 1).modulo(config.counterModulus) }
            }
            EventuallyAlways("Stab", uniqueToken)
        }
    }
}

package enum TokenRingChecks {
    package typealias Run = TokenRingModel.Machine.ValidationScenario

    package static let sixNodes: Run = .run("sixNodes",
                    configuration: .init(nodeCount: 6, counterModulus: 6),
                    checking: [.TypeOK, .Stab],
                    deadlock: nil)

    package static let apTokenRing: Run = .run("APTokenRing", configuration: .init(nodeCount: 6, counterModulus: 6), checking: [.TypeOK])

    package static let scenarios: [Run] = [sixNodes, apTokenRing]
}
