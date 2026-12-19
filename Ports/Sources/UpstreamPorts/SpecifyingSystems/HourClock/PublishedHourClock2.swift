// The modular clock step is checked against the original twelve-hour clock.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/HourClock/HourClock2.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("PublishedHourClock2") @TLAModel
package struct PublishedHourClock2Model {
    private(set) package var hr: Int = #anyOf(1...12)

    @TLAName("HCnxt") @Action mutating func tick() {
        hr = hr == 12 ? 1 : hr + 1
    }

    @TLAName("HC2") @Refinement(behavior: .initialAndNext) var moduloClock: HourClock2Model.State {
        .init(hr: hr)
    }
}

package enum PublishedHourClock2Checks {
    package typealias Run = PublishedHourClock2Model.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        checking: [.HC2])

    package static let scenarios = [upstream]
}
