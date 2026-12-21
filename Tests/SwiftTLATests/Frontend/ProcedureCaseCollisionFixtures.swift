import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProcedureCaseCollisionWorker {
    private(set) var value = 0

    @Process private static func run() async throws {
        try await begin()
        try await measure()
        try await finish()
    }

    @Step private mutating func begin() { value = 1 }

    @TLAName("Measure") private mutating func measure() async throws {
        try await update()
    }

    @TLAName("Done") @Step private mutating func update() { value = 2 }

    @Step private mutating func finish() { value = 3 }

    @TLAName("Manual") @Action mutating func procedure_Measure_Done() throws {
        try #when(value == 3)
        value = 4
    }

    // swiftlint:disable:next identifier_name
    @TLAName("Terminating_2") @Action mutating func Terminating() throws {
        try #when(value == 4)
        value = 5
    }
}
