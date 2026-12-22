import SwiftTLA
import SwiftTLAMacros

@TLAModel struct NestedProcedureArguments {
    private(set) var number = 0

    @Process private static func run() async throws {
        try await outer(7)
        try await record()
    }

    private func outer(_ number: Int) async throws { try await inner(number + 1) }
    private func inner(_ number: Int) async throws { try await put(number * 2) }
    @Step private mutating func put(_ input: Int) { number = input }
    @Step private mutating func record() { number += 1 }
}
