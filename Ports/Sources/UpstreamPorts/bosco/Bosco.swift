// A process broadcasts its proposal, then counts distinct senders before deciding or passing a value to consensus.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/bosco/bosco.tla
// APbosco imports the same protocol and selects the same five invariants.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BoscoModel {
    package enum Echo: String, CaseIterable, Sendable {
        case zero = "ECHO0", one = "ECHO1"
    }

    package enum Phase: String, CaseIterable, Sendable {
        case v0 = "V0", v1 = "V1", s0 = "S0", s1 = "S1", d0 = "D0", d1 = "D1", u0 = "U0", u1 = "U1"
    }

    package struct Vote: Hashable, FormalCollectionElement {
        package let sender: Int
        package let echo: Echo
    }

    package struct Configuration {
        @TLAName("N") package let population: Int
        @TLAName("T") package let tolerance: Int
        @TLAName("F") package let faultyCount: Int
    }

    package struct State {
        @TLAName("pc") package var phase: [Int: Phase]
        @TLAName("rcvd") package var received: [Int: FormalSet<Vote>]
        package var sent: FormalSet<Vote> = FormalSet<Vote>()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Step") case receiveAndAdvance(process: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "bosco") { (scope: SpecificationScope, config: Configuration.Fields) in
            let population = config.population
            let tolerance = config.tolerance
            let faultyCount = config.faultyCount
            Assume(faultyCount >= 0 && tolerance >= faultyCount && population > 3 * tolerance)
            let decideAt = (population + 3 * tolerance).integerDivided(by: 2) + 1
            let proposeAt = (population - tolerance).integerDivided(by: 2) + 1
            let senders = IntRange(1, through: population)
            let correct = IntRange(1, through: population - faultyCount)
            let faulty = IntRange(population - faultyCount + 1, through: population)
            let echoes = Set<Echo>([.zero, .one])
            let messages = senders.flatMapping { sender in echoes.mapping { echo in Vote.expression(sender: sender, echo: echo) } }
            let byzantineVotes = faulty.flatMapping { sender in echoes.mapping { echo in Vote.expression(sender: sender, echo: echo) } }

            let state = State.initially(in: scope,
                phase: .oneOf(Functions(from: correct, to: Set<Phase>([.v0, .v1]))),
                received: .value(Dictionary<Int, FormalSet<Vote>>.mapping(over: correct) { _ in FormalSet<Vote>() }))

            Do(Action.Label.receiveAndAdvance, over: correct) { process in
                With(Subsets(of: state.sent.union(byzantineVotes))) { inbox in
                    Guard(state.received[process].isSubset(of: inbox))
                    state.received[process].set(inbox)
                    let zeros = inbox.filter { vote in vote.echo == Echo.zero }.count
                    let ones = inbox.filter { vote in vote.echo == Echo.one }.count
                    let reachedQuorum = inbox.mapping { vote in vote.sender }.count >= population - tolerance
                    Either {
                        When(state.phase[process] == Phase.v0) {
                            state.sent.insert(Vote.expression(sender: process, echo: Echo.zero))
                            state.phase[process].set(Phase.s0)
                        }
                        When(state.phase[process] == Phase.v1) {
                            state.sent.insert(Vote.expression(sender: process, echo: Echo.one))
                            state.phase[process].set(Phase.s1)
                        }
                        When(reachedQuorum && (state.phase[process] == Phase.s0 || state.phase[process] == Phase.s1)) {
                            Either {
                                When(zeros >= decideAt) { state.phase[process].set(Phase.d0) }
                                When(ones >= decideAt) { state.phase[process].set(Phase.d1) }
                                When(zeros < decideAt && ones < decideAt) {
                                    Either {
                                        When(zeros >= proposeAt && ones < proposeAt) { state.phase[process].set(Phase.u0) }
                                        When(ones >= proposeAt && zeros < proposeAt) { state.phase[process].set(Phase.u1) }
                                        When(zeros >= proposeAt && ones >= proposeAt) {
                                            state.phase[process].set(If(state.phase[process] == Phase.s0, then: Phase.u0, else: Phase.u1))
                                        }
                                    }
                                }
                            }
                        }
                        When(true) { Skip() }
                    }
                }
            }
            Invariant("TypeOK") {
                state.sent.isSubset(of: messages)
                Functions(from: correct, to: Phase.all).contains(state.phase)
                state.received.keys == correct && correct.allSatisfy { process in state.received[process].isSubset(of: messages) }
            }
            let decidedZero = correct.contains { process in state.phase[process] == Phase.d0 }
            let decidedOne = correct.contains { process in state.phase[process] == Phase.d1 }
            Invariant("Lemma3_0") { !decidedZero || !decidedOne }
            Invariant("Lemma3_1") { !decidedOne || !decidedZero }
            Invariant("Lemma4_0") { !decidedZero || !correct.contains { process in state.phase[process] == Phase.u1 } }
            Invariant("Lemma4_1") { !decidedOne || !correct.contains { process in state.phase[process] == Phase.u0 } }
        }
    }
}

package enum BoscoChecks {
    package typealias Run = BoscoModel.Machine.ValidationScenario

    package static let fourProcesses = Run.run("FourProcesses",
        configuration: .init(population: 4, tolerance: 1, faultyCount: 1),
        checking: [.TypeOK, .Lemma3_0, .Lemma3_1, .Lemma4_0, .Lemma4_1])

    package static let twoCorrectProcesses = Run.run("TwoCorrectProcesses",
        configuration: .init(population: 2, tolerance: 0, faultyCount: 0),
        checking: [.TypeOK, .Lemma3_0, .Lemma3_1, .Lemma4_0, .Lemma4_1])
}
