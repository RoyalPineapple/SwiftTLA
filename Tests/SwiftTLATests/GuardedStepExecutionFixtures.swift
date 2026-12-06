import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GuardedAlgorithm {
    enum Step: String, CaseIterable { case choose, finish }

    static var spec: TLASpec {
        #spec("GuardedAlgorithm") {
            let guardedAlgorithm = Algorithm(label: "GuardedAlgorithm", scoped: { scope in
                let ready = scope.sharedVar(initiallyIn: 0...1)
                let value = scope.sharedVar(initial: 0)
                Do(Step.choose, when: ready == 1) {
                    Assign(value, to: 1 / ready)
                    Choose(1...2) { choice in Assign(value, to: value * choice) }
                    Goto(Step.finish)
                }
                Do(Step.finish) { Stop() }
            })
            guardedAlgorithm
        }
    }
}

@TLAModel
struct GuardedProcesses {
    enum Node: String, CaseIterable, FiniteTLAValueDomain { case first, second }
    enum Step: String, CaseIterable { case enter, prepare, body, finish }
    enum Routine: String, CaseIterable { case choose }

    static var spec: TLASpec {
        #spec("GuardedProcesses") {
            let guardedProcesses = Algorithm(label: "GuardedProcesses", scoped: { scope in
                let entryReady = scope.sharedVar(initiallyIn: 0...1)
                let bodyReady = scope.sharedVar(initiallyIn: 0...1)
                let value = scope.sharedVar(initial: 0)
                Procedure(Routine.choose, parameters: Int.self) { divisor in
                    While(Step.prepare, divisor > 0 && value == 1) {
                        Assert(divisor > 0 && value == 1)
                        Assign(value, to: 3)
                    }
                    Do(Step.body, when: divisor > 0) {
                        Assign(value, to: 1 / divisor)
                        Choose(0...2) { choice in
                            Assign(value, to: value * choice)
                            Guard(value > 0)
                        }
                        Return()
                    }
                }
                Each(Node.all) { _ in
                    Do(Step.enter, when: entryReady == 1) {
                        Assign(value, to: 1 / entryReady)
                        Choose(0...1) { choice in
                            Assign(value, to: value * choice)
                            Guard(value == 1)
                        }
                        Call(Routine.choose, with: bodyReady.expr)
                    }
                    Do(Step.finish) { Stop() }
                }
            })
            guardedProcesses
        }
    }
}

@TLAModel
struct CheckedGuardOverflow {
    enum Step: String, CaseIterable { case advance }

    static var spec: TLASpec {
        #spec("CheckedGuardOverflow") {
            let algorithm = Algorithm(label: "CheckedGuardOverflow", scoped: { scope in
                let count = scope.sharedVar(_name: "count", initiallyIn: Set<Int>([1, 9_223_372_036_854_775_807]))
                Do(Step.advance) {
                    Guard(count + 1 > 0)
                    Assign(count, to: 0)
                }
            })
            algorithm
        }
    }
}

@TLAModel
struct PrioritizedStep {
    enum Step: String, CaseIterable { case select }

    static var spec: TLASpec {
        #spec("PrioritizedStep") { scope in
            let input = scope.sharedVar(initiallyIn: 0...3)
            let value = scope.sharedVar(initial: 0)
            Do(Step.select) {
                If(input == 0) { value.set(10) }
                    .ElseIf(6 / input >= 3) { value.set(20) }
                    .ElseIf(input <= 2) { value.set(30) }
                    else: { value.set(40) }
                Guard(value != 40)
            }
        }
    }
}
