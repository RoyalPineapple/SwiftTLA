import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum DieHarderChecks {
    package typealias Run = PortCheck<DieHarderModel.Machine>

    package static var mcDieHarder: Run {
        get throws {
            .init("MCDieHarder",
                     configuration: .init(jugs: ["j1", "j2"], capacities: TotalMap(["j1": 3, "j2": 5]), goal: 4),
                     checking: [.TypeOK],
                     expectingViolations: [.NotSolved])
        }
    }

    package static var apDieHarder: Run {
        get throws {
            .init("APDieHarder",
                     configuration: .init(jugs: ["small_OF_JUG", "big_OF_JUG"], capacities: TotalMap(["small_OF_JUG": 3, "big_OF_JUG": 5]), goal: 4),
                     checking: [.TypeOK])
        }
    }

    package static var threeJugs: Run {
        get throws {
            .init("ThreeJugs", configuration: .init(jugs: ["cup", "flask", "pot"],
                     capacities: TotalMap(["cup": 1, "flask": 2, "pot": 3]), goal: 1), checking: [.TypeOK])
        }
    }
    package static var scenarios: [Run] { get throws { try [mcDieHarder, apDieHarder, threeJugs] } }
}
