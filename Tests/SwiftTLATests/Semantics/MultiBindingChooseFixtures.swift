import SwiftTLA
import SwiftTLAMacros

/// One turn picks a value from each of two ordered ranges and stores both in `selected`.
@TLAName("MultiBindingChoose") @TLAModel
struct MultiBindingChooseModel {
    private(set) var selected: Int = 0

    @TLAName("multiBindingChoose") @Process
    private static func run() async throws {
        try await choose()
    }

    @Step private mutating func choose() throws {
        let first = try #oneOf(1...2)
        let second = try #oneOf(10...11)
        selected = first * 100 + second
    }
}
