// Each process raises its flag, then reads its predecessor’s flag. At least one process must see a raised flag.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/TeachingConcurrency/Simple.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TeachingSimpleModel {
    package struct Configuration: Sendable {
        @TLAName("N") package let processCount: Int
    }

    package struct State {
        @TLAName("x") package var flags: [Int: Int]
        @TLAName("y") package var observations: [Int: Int]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("a") case raiseFlag(process: Int)
        @TLAName("b") case readPredecessor(process: Int)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Simple") { (model: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            Assume(config.processCount > 0)
            let processes = 0..<config.processCount

            let zeros = Dictionary<Int, Int>.mapping(over: processes) { _ in 0 }
            let state = State.initially(in: model, flags: .value(zeros), observations: .value(zeros))

            Algorithm("Simple") {
                Each(processes) { process in
                    Do(Action.Label.raiseFlag) {
                        state.flags[process].set(1)
                    }
                    Do(Action.Label.readPredecessor) {
                        let predecessor = If(process == 0, then: config.processCount - 1, else: process - 1)
                        state.observations[process].set(state.flags[predecessor])
                    }
                }

                let typeOK = state.flags.keys == processes && state.observations.keys == processes && processes.allSatisfy { process in
                    (0...1).contains(state.flags[process]) && (0...1).contains(state.observations[process])
                        && (At(Action.Label.raiseFlag, process) || At(Action.Label.readPredecessor, process) || Finished(process))
                }
                let everyoneFinished = processes.allSatisfy { process in Finished(process) }
                let someoneSawFlag = processes.contains { process in state.observations[process] == 1 }
                Invariant("PCorrect") { !everyoneFinished || someoneSawFlag }
                Invariant("TypeOK") { typeOK }
                Invariant("Inv") {
                    typeOK
                    processes.allSatisfy { process in
                        !(At(Action.Label.readPredecessor, process) || Finished(process)) || state.flags[process] == 1
                    }
                    !everyoneFinished || someoneSawFlag
                }
            }

        }
    }
}

package enum TeachingSimpleChecks {
    package typealias Run = TeachingSimpleModel.Machine.ValidationScenario

    package static let published = Run.run("simpleValidation", label: "Simple", configuration: .init(processCount: 5), checking: [.Inv, .PCorrect, .TypeOK])

    package static let threeProcesses = Run.run("ThreeProcesses", configuration: .init(processCount: 3), checking: [.Inv, .PCorrect, .TypeOK])
}
