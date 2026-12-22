import SwiftTLA
import SwiftTLAMacros

// A field and an action or step that share a formal name: the action keeps it and the field becomes `number2`,
// in the TLA+ export and in the checked machine alike.

@TLAModel
struct ClashingExactAction {
    private(set) var number = 0
    @TLAName("number") @Action mutating func numberIt() throws {
        try #when(number == 0)
        number = 1
    }
}

@TLAModel
struct ClashingExactStep {
    private(set) var number = 0
    @Process private static func run() async throws {
        try await numberIt()
    }
    @TLAName("number") @Step private mutating func numberIt() {
        number = 1
    }
}

@TLAModel
struct ClashingPlainAction {
    private(set) var number = 0
    @Action mutating func number(_ big: Bool) throws {
        try #when(number == 0)
        number = big ? 2 : 1
    }
}
