import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QualifiedChoiceBindingModel {
    private(set) var value: Int = SwiftTLA.anyOf([0, 1])

    private func oneOf(named value: Int) -> Int { value }

    @Action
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

    private(set) var value: Int = 0

    @Process("retry")
    private static func run() async throws {
        try await advance()
        try await finish()
    }

    @Step private mutating func advance() -> Retry {
        if value == 0 {
            value = 1
            return .pending
        } else {
            return .completed()
        }
    }

    @Step private mutating func finish() { value = 2 }
}

