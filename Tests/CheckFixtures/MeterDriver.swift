import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct MeterCell {
    private(set) var value = 0

    @Action mutating func mark() { value = 1 }
}

@TLAModel
struct MeterDesk {
    @Outputs enum Output: Hashable, Sendable { case measured }

    @Owned private(set) var cell = MeterCell()

    @Action mutating func read(adjusted: Bool) -> Int {
        outputs.measured()
        return adjusted ? cell.value + 1 : cell.value
    }

    @Process private static func run() async throws {
        while true { try await tick() }
    }

    @Step private mutating func tick() throws {
        try #when(cell.value == 0)
        cell.mark()
    }
}

typealias MeterDriver = Driver<MeterDesk>
