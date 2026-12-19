// A clock can start at any hour and wraps from twelve to one on a tick.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/HourClock/HourClock.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("HourClock") @TLAModel
package struct HourClockModel {
    private(set) package var hr: Int = #anyOf(1...12)

    @TLAName("Clock") @Process
    private static func clock() async throws {
        while true {
            try await tick()
        }
    }

    @TLAName("HCnxt") @Step private mutating func tick() {
        hr = hr == 12 ? 1 : hr + 1
    }

    @TLAName("HCini") @Invariant var validHour: Bool { (1...12).contains(hr) }
}

package enum HourClockChecks {
    package typealias Run = HourClockModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        checking: [.HCini])

    package static let scenarios = [upstream]
}
