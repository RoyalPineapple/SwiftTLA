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
