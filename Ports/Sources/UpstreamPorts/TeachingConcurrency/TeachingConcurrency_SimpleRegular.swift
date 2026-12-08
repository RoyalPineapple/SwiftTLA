// Each process raises a flag in two steps. A neighbor reading during the write may see either value.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/TeachingConcurrency/SimpleRegular.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TeachingSimpleRegularModel {
    package struct Configuration: Sendable {
        @TLAName("N") package let processCount: Int
    }

    package struct State {
        @TLAName("x") package var flags: [Int: Set<Int>]
        @TLAName("y") package var observations: [Int: Int]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("a1") case beginWrite(process: Int)
        @TLAName("a2") case finishWrite(process: Int)
        @TLAName("b") case readPredecessor(process: Int)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SimpleRegular") { (model: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            Assume(config.processCount > 0)
            let processes = 0..<config.processCount

            let state = State.initially(in: model,
                flags: .value(Dictionary<Int, Set<Int>>.mapping(over: processes) { _ in Set<Int>([0]) }),
                observations: .value(Dictionary<Int, Int>.mapping(over: processes) { _ in 0 }))
            Algorithm("SimpleRegular") {
                Each(processes) { process in
                    Do(Action.Label.beginWrite) {
                        state.flags[process].set(Set<Int>([0, 1]))
                    }
                    Do(Action.Label.finishWrite) {
                        state.flags[process].set(Set<Int>([1]))
                    }
                    Do(Action.Label.readPredecessor) {
                        let predecessor = If(process == 0, then: config.processCount - 1, else: process - 1)
                        With(state.flags[predecessor]) { value in
                            state.observations[process].set(value.expr)
                        }
                    }
                }

                let typeOK = state.flags.keys == processes && state.observations.keys == processes && processes.allSatisfy { process in
                    !state.flags[process].isEmpty && state.flags[process].isSubset(of: Set<Int>([0, 1]))
                        && (0...1).contains(state.observations[process])
                        && (At(Action.Label.beginWrite, process) || At(Action.Label.finishWrite, process)
                            || At(Action.Label.readPredecessor, process) || Finished(process))
                }
                let everyoneFinished = processes.allSatisfy { process in Finished(process) }
                let someoneSawFlag = processes.contains { process in state.observations[process] == 1 }
                Invariant("PCorrect") { !everyoneFinished || someoneSawFlag }
                Invariant("TypeOK") { typeOK }
                Invariant("Inv") {
                    typeOK
                    processes.allSatisfy { process in
                        !(At(Action.Label.readPredecessor, process) || Finished(process)) || state.flags[process] == Set<Int>([1])
                    }
                    !everyoneFinished || someoneSawFlag
                }
            }
        }
    }
}

package enum TeachingSimpleRegularChecks {
    package typealias Run = TeachingSimpleRegularModel.Machine.ValidationScenario

    package static let published = Run.run("simpleRegularValidation", label: "SimpleRegular", configuration: .init(processCount: 8), checking: [.Inv, .PCorrect, .TypeOK])

    package static let fourProcesses = Run.run("FourProcesses", configuration: .init(processCount: 4), checking: [.Inv, .PCorrect, .TypeOK])
}
