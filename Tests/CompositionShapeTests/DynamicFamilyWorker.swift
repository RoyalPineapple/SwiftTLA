import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DynamicFamilyWorker {
    private(set) var order: [Bool] = []

    private(set) var resumed = false

    @Action mutating func resume() { resumed = true }

    @Process private static func run(_ member: Bool) async throws {
        try await record(member)
    }

    @Step private mutating func record(_ member: Bool) throws {
        try #when(order.isEmpty || resumed)
        order.append(member)
    }
}
