import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum CatChecks {
    package typealias Run = PortCheck<CatModel.Machine>

    package static var catEvenBoxes: Run {
        .init("CatEvenBoxes", configuration: .init(boxCount: 6), checking: [.TypeOK, .Victory])
    }

    package static var catOddBoxes: Run {
        .init("CatOddBoxes", configuration: .init(boxCount: 5), checking: [.TypeOK, .Victory])
    }

    package static var apCat: Run {
        .init("APCat", configuration: .init(boxCount: 4), checking: [.TypeOK])
    }

    package static var scenarios: [Run] { [catEvenBoxes, catOddBoxes, apCat] }
}
