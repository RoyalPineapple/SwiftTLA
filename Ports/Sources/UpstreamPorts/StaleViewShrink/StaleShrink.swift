// Nodes decide whether to give up a resource using snapshots up to L ticks old.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/StaleViewShrink/StaleShrink.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum StaleShrink {
    package typealias PastView = Pair<Set<Int>, Set<Int>>

    package struct Configuration {
        @TLAName("Nodes") package let nodes: Set<Int>
        @TLAName("R") package let minimumHolders: Int
        @TLAName("L") package let maximumLag: Int
        @TLAName("D") package let waitTicks: Int
        @TLAName("Rule") package let rule: FormalString
    }

    package struct State {
        package var now = 0
        package var holds: Set<Int>
        package var intent: [Int: Int]
        package var announced: Set<Int> = []
        package var snapshots: [PastView] = []
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Announce") case announce(node: Int)
        @TLAName("Recheck") case recheck(node: Int)
        @TLAName("AdvanceTime") case advanceTime
        @TLAName("Done") case done
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "StaleShrink") {
            (scope: SpecificationScope, config: Configuration.Fields) in
            let nodes = config.nodes
            let isPatient = config.rule == "patient"
            Assume(!nodes.isEmpty && nodes.allSatisfy { n in n >= 0 })
            Assume(config.minimumHolders >= 0 && config.maximumLag > 0 && config.waitTicks > 0)
            Assume(isPatient || config.rule == "tb")
            let announcementWindow = config.waitTicks + 2 * config.maximumLag + 1
            let horizon = announcementWindow + config.waitTicks + 2 + If(isPatient, then: nodes.count * (announcementWindow + 1), else: 0)
            let state = State.initially(in: scope,
                holds: .value(nodes),
                intent: .value(Dictionary<Int, Int>.mapping(over: nodes) { _ in 0 }))

            Do(Action.Label.announce, over: nodes) { node in
                Guard(state.now < announcementWindow && state.holds.contains(node) && !state.announced.contains(node))
                state.intent[node].set(state.now + config.waitTicks)
                state.announced.insert(node)
            }

            Do(Action.Label.recheck, over: nodes) { node in
                Guard(state.holds.contains(node) && state.intent[node] == state.now && state.intent[node] != 0)
                With(IntRange(1, through: config.maximumLag)) { age in
                    let view = If(state.now >= age,
                        then: state.snapshots.at(state.snapshots.count - age + 1),
                        else: Pair<Set<Int>, Set<Int>>.literal(nodes, Set<Int>()))
                    let holders = view.first().removing(node)
                    let announcersInView = view.second()
                    let lowerIDs = announcersInView.filter { other in other < node }
                    let higherIDs = announcersInView.filter { other in other > node }
                    // V3 discounts lower IDs only. V6 discounts every other announcer.
                    let discounted = If(isPatient, then: announcersInView.removing(node), else: lowerIDs)
                    let canLeave = holders.subtracting(discounted).count >= config.minimumHolders
                    let shouldWait = isPatient && !canLeave && !higherIDs.isEmpty && lowerIDs.isEmpty
                    If(canLeave) { state.holds.remove(node) }
                    state.intent[node].set(If(shouldWait, then: state.now + 1, else: 0))
                }
            }

            Do(Action.Label.advanceTime) {
                Guard(state.now < horizon)
                Guard(state.holds.allSatisfy { n in state.intent[n] != state.now || state.intent[n] == 0 })
                let announcers = nodes.filter { n in state.intent[n] != 0 }
                let history = state.snapshots.appending(Pair<Set<Int>, Set<Int>>.literal(state.holds, announcers))
                state.snapshots.set(If(history.count > config.maximumLag, then: history.tail(), else: history))
                state.now += 1
            }
            Do(Action.Label.done) {
                Guard(state.now == horizon)
            }

            Invariant("TypeOK") {
                state.now >= 0 && state.now <= horizon
                state.holds.isSubset(of: nodes) && state.announced.isSubset(of: nodes)
                state.intent.keys == nodes
                nodes.allSatisfy { n in state.intent[n] >= 0 && state.intent[n] <= horizon + config.waitTicks }
                state.snapshots.count <= config.maximumLag
                IntRange(1, through: state.snapshots.count).allSatisfy { i in
                    let view = state.snapshots.at(i)
                    return view.first().isSubset(of: nodes) && view.second().isSubset(of: nodes)
                }
            }
            Invariant("Safety") { state.holds.count >= config.minimumHolders }
            Invariant("Progress") {
                state.now != horizon || state.announced.isEmpty || nodes.count <= config.minimumHolders || state.holds != nodes
            }
        }
    }
}

package enum StaleShrinkChecks {
    package typealias Run = StaleShrink.Machine.ValidationScenario

    private static func run(_ name: String, waitTicks: Int, rule: FormalString, losesSafety: Bool) -> Run {
        .run(name, configuration: .init(nodes: [1, 2, 3, 4], minimumHolders: 1, maximumLag: 2, waitTicks: waitTicks, rule: rule),
             checking: losesSafety ? [.TypeOK, .Progress] : [.TypeOK, .Safety, .Progress],
             expectingViolations: losesSafety ? [.Safety] : [])
    }

    package static let patient = run("StaleShrink", waitTicks: 2, rule: "patient", losesSafety: false)
    package static let patientWait = run("StaleShrinkV6Wait2x", waitTicks: 4, rule: "patient", losesSafety: false)
    package static let cascade = run("StaleShrinkV3Cascade", waitTicks: 4, rule: "tb", losesSafety: true)
    package static let tooShort = run("StaleShrinkV6TooShort", waitTicks: 1, rule: "patient", losesSafety: true)
    package static let scenarios = [patient, patientWait, cascade, tooShort]
}
