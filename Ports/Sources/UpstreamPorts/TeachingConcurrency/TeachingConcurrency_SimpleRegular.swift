// Each process raises a flag in two steps. A neighbor reading during the write may see either value.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/TeachingConcurrency/SimpleRegular.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TeachingSimpleRegularModel: Sendable {
    private enum Step: String, CaseIterable {
        case beginWrite = "a1"
        case finishWrite = "a2"
        case readPredecessor = "b"
    }

    package static var spec: TLASpec {
        #spec("SimpleRegular") { model in
            Extends(.integers)
            let processCount = model.parameter(tlaName: "N", as: Int.self, in: Int.all)
            Assume(processCount > 0)
            let processes = 0..<processCount

            Algorithm("SimpleRegular") { scope in
                let flags = scope.sharedVar(tlaName: "x", initial:
                    Dictionary<Int, Set<Int>>.mapping(over: processes) { _ in Set<Int>([0]) })
                let observations = scope.sharedVar(tlaName: "y", initial:
                    Dictionary<Int, Int>.mapping(over: processes) { _ in 0 })

                Each(processes) { process in
                    Do(Step.beginWrite) {
                        flags[process].set(Set<Int>([0, 1]))
                    }
                    Do(Step.finishWrite) {
                        flags[process].set(Set<Int>([1]))
                    }
                    Do(Step.readPredecessor) {
                        let predecessor = If(process == 0, then: processCount - 1, else: process - 1)
                        With(flags[predecessor]) { value in
                            observations[process].set(value.expr)
                        }
                    }
                }

                let typeOK = flags.keys == processes && observations.keys == processes && processes.allSatisfy { process in
                    !flags[process].isEmpty && flags[process].isSubset(of: Set<Int>([0, 1]))
                        && (0...1).contains(observations[process])
                        && (At(Step.beginWrite, process) || At(Step.finishWrite, process)
                            || At(Step.readPredecessor, process) || Finished(process))
                }
                let everyoneFinished = processes.allSatisfy { process in Finished(process) }
                let someoneSawFlag = processes.contains { process in observations[process] == 1 }
                Invariant("PCorrect") { !everyoneFinished || someoneSawFlag }
                Invariant("TypeOK") { typeOK }
                Invariant("Inv") {
                    typeOK
                    processes.allSatisfy { process in
                        !(At(Step.readPredecessor, process) || Finished(process)) || flags[process] == Set<Int>([1])
                    }
                    !everyoneFinished || someoneSawFlag
                }
            }

            Validation("simpleRegularValidation", label: "SimpleRegular") { Bind(processCount, to: 8) }
            Validation("FourProcesses") { Bind(processCount, to: 4) }
        }
    }
}
