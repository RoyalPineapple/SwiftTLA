// A process broadcasts its proposal, then counts distinct senders before deciding or passing a value to consensus.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/bosco/bosco.tla
// APbosco imports the same protocol and selects the same five invariants.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BoscoModel {
    package enum Echo: String, CaseIterable, Sendable {
        case zero = "ECHO0", one = "ECHO1"
        package static var defaultValue: Self { .zero }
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
        @TLAName("pc") package var phase: [Int: FormalString]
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
                phase: .oneOf(Functions(from: correct, to: Set<FormalString>(["V0", "V1"]))),
                received: .value(Dictionary<Int, FormalSet<Vote>>.mapping(over: correct) { _ in FormalSet<Vote>() }))

            Do(Action.Label.receiveAndAdvance, over: correct) { process in
                With(Subsets(of: state.sent.union(byzantineVotes))) { inbox in
                    Guard(state.received[process].isSubset(of: inbox))
                    state.received[process].set(inbox)
                    let zeros = inbox.filter { vote in vote.echo == Echo.zero }.count
                    let ones = inbox.filter { vote in vote.echo == Echo.one }.count
                    let reachedQuorum = inbox.mapping { vote in vote.sender }.count >= population - tolerance
                    Either {
                        When(state.phase[process] == "V0") {
                            state.sent.insert(Vote.expression(sender: process, echo: Echo.zero))
                            state.phase[process].set("S0")
                        }
                        When(state.phase[process] == "V1") {
                            state.sent.insert(Vote.expression(sender: process, echo: Echo.one))
                            state.phase[process].set("S1")
                        }
                        When(reachedQuorum && (state.phase[process] == "S0" || state.phase[process] == "S1")) {
                            Either {
                                When(zeros >= decideAt) { state.phase[process].set("D0") }
                                When(ones >= decideAt) { state.phase[process].set("D1") }
                                When(zeros < decideAt && ones < decideAt) {
                                    Either {
                                        When(zeros >= proposeAt && ones < proposeAt) { state.phase[process].set("U0") }
                                        When(ones >= proposeAt && zeros < proposeAt) { state.phase[process].set("U1") }
                                        When(zeros >= proposeAt && ones >= proposeAt) {
                                            state.phase[process].set(If(state.phase[process] == "S0", then: "U0", else: "U1"))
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
                Functions(from: correct, to: Set<FormalString>(["V0", "V1", "S0", "S1", "D0", "D1", "U0", "U1"])).contains(state.phase)
                state.received.keys == correct && correct.allSatisfy { process in state.received[process].isSubset(of: messages) }
            }
            let decidedZero = correct.contains { process in state.phase[process] == "D0" }
            let decidedOne = correct.contains { process in state.phase[process] == "D1" }
            Invariant("Lemma3_0") { !decidedZero || !decidedOne }
            Invariant("Lemma3_1") { !decidedOne || !decidedZero }
            Invariant("Lemma4_0") { !decidedZero || !correct.contains { process in state.phase[process] == "U1" } }
            Invariant("Lemma4_1") { !decidedOne || !correct.contains { process in state.phase[process] == "U0" } }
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
