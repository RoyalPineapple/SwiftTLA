// This clock computes the next hour with modular arithmetic in the Apalache example.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/HourClock/APHourClock2.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("HourClock2") @TLAModel
package struct HourClock2Model {
    private(set) package var hr: Int = #anyOf(1...12)

    @TLAName("HCnxt2") @Action mutating func tick() {
        hr = hr % 12 + 1
    }

    @TLAName("HCini") @Invariant var validHour: Bool { (1...12).contains(hr) }
}

package enum HourClock2Checks {
    package typealias Run = HourClock2Model.Machine.ValidationScenario

    package static let apUpstream = Run.run("apUpstream",
        label: "AP Upstream",
        checking: [.HCini])

    package static let scenarios = [apUpstream]
}
