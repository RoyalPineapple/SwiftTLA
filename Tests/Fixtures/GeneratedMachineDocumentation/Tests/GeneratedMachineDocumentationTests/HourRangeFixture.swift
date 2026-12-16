import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct HourRangeFixture {
    var hour: Int = -1

    @Process("clock") mutating func clock() async {
        while true { await tick() }
    }

    mutating func tick() { hour += 1 }

    @Invariant("ValidHour") var validHour: Bool { (0...23).contains(hour) }
}
