import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct HourRangeFixture {
    private(set) var hour: Int = -1

    @Process("clock") private static func clock() async throws {
        while true { try await tick() }
    }

    @Step private mutating func tick() { hour += 1 }

    @TLAName("ValidHour") @Invariant var validHour: Bool { (0...23).contains(hour) }
}
