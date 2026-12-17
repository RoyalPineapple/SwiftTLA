import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QualifiedChoiceBindingModel {
    var value: Int = SwiftTLA.anyOf([0, 1])

    private func oneOf(named value: Int) -> Int { value }

    @Action("choose")
    mutating func choose() throws {
        let selected = try SwiftTLA.oneOf([2, 4])
        if try SwiftTLA.oneOf([false, true]) {
            value = selected
        } else {
            value = oneOf(named: 7)
        }
    }
}

@TLAModel
struct ProgressAliasBindingModel {
    enum Progress<Value> {
        case pending

        static func completed() -> Self { .pending }
    }

    typealias Retry = SwiftTLA.Progress<Void>

    var value: Int = 0

    @Process("retry")
    static func run() async throws {
        try await advance()
        try await finish()
    }

    private mutating func advance() -> Retry {
        if value == 0 {
            value = 1
            return .pending
        } else {
            return .completed()
        }
    }

    private mutating func finish() { value = 2 }
}

@TLAModel
struct QualifiedFairnessBindingModel {
    typealias Rule = SwiftTLA.FairnessRule<Action>

    var flag: Bool = false

    @Action("flip", fairness: SwiftTLA.ActionFairness.weak)
    mutating func flip() { flag = !flag }

    @Fairness var schedule: Rule { Rule.strong(.next) }
}
