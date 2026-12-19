import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum PrisonerSingleSwitchChecks {
    package typealias Run = PortCheck<PrisonerSingleSwitchModel.Machine>

    private static let group: Set<String> = ["Alice", "Bob", "Eve"]
    package static let prisonerValidation = run("prisonerValidation", label: "Prisoner", prisoners: group, unknownLight: false)
    package static let prisonerLightUnknown = run("PrisonerLightUnknown", prisoners: group, unknownLight: true)
    package static let prisonerSolo = run("PrisonerSolo", prisoners: ["Alice"], unknownLight: false)
    package static let prisonerSoloLightUnknown = run("PrisonerSoloLightUnknown", prisoners: ["Alice"], unknownLight: true)

    private static func run(_ name: String, label: String? = nil, prisoners: Set<String>, unknownLight: Bool) -> Run {
        .init(name, label: label, configuration: .init(prisoners: prisoners, initialLightIsUnknown: unknownLight),
             checking: [.TypeOK, .VictoryOK, .Terminating])
    }

    package static let scenarios = [prisonerValidation, prisonerLightUnknown, prisonerSolo, prisonerSoloLightUnknown]
}
