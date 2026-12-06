// Each process raises its flag, then reads its predecessor’s flag. At least one process must see a raised flag.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/TeachingConcurrency/Simple.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TeachingSimpleModel: Sendable {
    private enum Step: String, CaseIterable {
        case raiseFlag = "a"
        case readPredecessor = "b"
    }

    package static var spec: TLASpec {
        #spec("Simple") { model in
            Extends(.integers)
            let processCount = model.parameter(tlaName: "N", as: Int.self, in: Int.all)
            Assume(processCount > 0)
            let processes = 0..<processCount

            Algorithm("Simple") { scope in
                let zeros = Dictionary<Int, Int>.mapping(over: processes) { _ in 0 }
                let flags = scope.sharedVar(tlaName: "x", initial: zeros)
                let observations = scope.sharedVar(tlaName: "y", initial: zeros)

                Each(processes) { process in
                    Do(Step.raiseFlag) {
                        flags[process].set(1)
                    }
                    Do(Step.readPredecessor) {
                        let predecessor = If(process == 0, then: processCount - 1, else: process - 1)
                        observations[process].set(flags[predecessor])
                    }
                }

                let typeOK = flags.keys == processes && observations.keys == processes && processes.allSatisfy { process in
                    (0...1).contains(flags[process]) && (0...1).contains(observations[process])
                        && (At(Step.raiseFlag, process) || At(Step.readPredecessor, process) || Finished(process))
                }
                let everyoneFinished = processes.allSatisfy { process in Finished(process) }
                let someoneSawFlag = processes.contains { process in observations[process] == 1 }
                Invariant("PCorrect") { !everyoneFinished || someoneSawFlag }
                Invariant("TypeOK") { typeOK }
                Invariant("Inv") {
                    typeOK
                    processes.allSatisfy { process in
                        !(At(Step.readPredecessor, process) || Finished(process)) || flags[process] == 1
                    }
                    !everyoneFinished || someoneSawFlag
                }
            }

            Validation("simpleValidation", label: "Simple") { Bind(processCount, to: 5) }
            Validation("SixProcesses") { Bind(processCount, to: 6) }
        }
    }
}
