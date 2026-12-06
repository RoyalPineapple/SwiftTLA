import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConfiguredWideIntegerSuccessModel: ParameterlessGeneratedModel {
    enum Step: String, CaseIterable { case add }

    static var spec: TLASpec {
        #spec("ConfiguredWideIntegerSuccess") { scope in
            let small = scope.sharedVar(initial: 0)
            let maximum = scope.sharedVar(initial: 0)
            let committed = scope.sharedVar(initial: false)
            Do(Step.add) {
                Assign(small, to: 2_147_483_647)
                Assign(small, to: small + 1)
                Assign(maximum, to: 9_223_372_036_854_775_807)
                Assign(maximum, to: maximum + 0)
                Assign(committed, to: true)
            }
            let add = Expect(sending: .add, from: .init(small: 0, maximum: 0, committed: false),
                toProduce: .init(small: 2_147_483_648, maximum: Int.max, committed: true))
            Validation("wideSend") {}.checking(only: [add])
            Invariant("CommittedValues") {
                !committed || (small == 2_147_483_648 && maximum == 9_223_372_036_854_775_807)
            }
        }
    }
}

@TLAModel
struct ConfiguredWideIntegerParameterModel {
    enum Step: String, CaseIterable { case add }

    static var spec: TLASpec {
        #spec("ConfiguredWideIntegerParameter") { scope in
            let increment = scope.parameter(as: Int.self, in: 1...2)
            let ceiling = scope.parameter(as: Int.self, in: Set<Int>([9_223_372_036_854_775_807]))
            let value = scope.sharedVar(initial: 2_147_483_647)
            Do(Step.add, when: value == 2_147_483_647) { value += increment }
            Invariant("UnderCeiling") { value <= ceiling }
            Validation("Boundary") {
                Bind(increment, to: 2)
                Bind(ceiling, to: Int.max)
            }
        }
    }
}

@TLAModel
struct ConditionalArithmeticModel: ParameterlessGeneratedModel {
    enum Step: String, CaseIterable { case copy, arm }

    static var spec: TLASpec {
        #spec("ConditionalArithmetic") { scope in
            let start = scope.sharedVar(initial: 1)
            let limit = scope.sharedVar(initial: 9_223_372_036_854_775_807)
            let armed = scope.sharedVar(initial: false)
            let first = scope.sharedVar(initial: 0)
            let second = scope.sharedVar(initial: 0)
            let end = start + 1
            let clipped = If(limit < end, then: limit, else: end)
            let selected = If(armed, then: limit + 2, else: clipped)
            Do(Step.copy) {
                first.set(selected)
                second.set(selected)
            }
            Do(Step.arm) { armed.set(true) }
        }
    }
}
