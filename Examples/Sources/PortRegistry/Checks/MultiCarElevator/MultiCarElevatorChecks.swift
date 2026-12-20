import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum MultiCarElevatorChecks {
    package typealias Run = PortCheck<MultiCarElevator.Machine>

    package static var elevatorLivenessLarge: Run {
        get throws {
            .init("ElevatorLivenessLarge",
                     configuration: .init(people: [.p1, .p2], carIDs: [.e1, .e2], floorCount: 3),
                     checking: [.TypeInvariant, .SafetyInvariant, .TemporalInvariant])
        }
    }

    package static var elevatorLivenessMedium: Run {
        get throws {
            .init("ElevatorLivenessMedium",
                     configuration: .init(people: [.p1, .p2], carIDs: [.e1, .e2], floorCount: 2),
                     checking: [.TypeInvariant, .SafetyInvariant, .TemporalInvariant])
        }
    }

    package static var elevatorSafetyLarge: Run {
        get throws {
            .init("ElevatorSafetyLarge",
                     configuration: .init(people: [.p1, .p2, .p3], carIDs: [.e1, .e2], floorCount: 5),
                     checking: [.TypeInvariant, .SafetyInvariant])
        }
    }

    package static var elevatorSafetyMedium: Run {
        get throws {
            .init("ElevatorSafetyMedium",
                     configuration: .init(people: [.p1, .p2, .p3], carIDs: [.e1, .e2, .e3], floorCount: 3),
                     checking: [.TypeInvariant, .SafetyInvariant])
        }
    }

    package static var elevatorSafetySmall: Run {
        get throws {
            .init("ElevatorSafetySmall",
                     configuration: .init(people: [.p1, .p2], carIDs: [.e1, .e2], floorCount: 2),
                     checking: [.TypeInvariant, .SafetyInvariant])
        }
    }

    package static var scenarios: [Run] {
        get throws { try [elevatorLivenessLarge, elevatorLivenessMedium, elevatorSafetyLarge, elevatorSafetyMedium, elevatorSafetySmall] }
    }
}
