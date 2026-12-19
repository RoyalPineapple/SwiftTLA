import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ChameneosChecks {
    package typealias Run = PortCheck<ChameneosModel.Machine>

    package static let chameneos = run("Chameneos", meetingLimit: 4, creatureCount: 4)
    package static let oneMeeting = run("OneMeeting", meetingLimit: 1, creatureCount: 2)

    private static func run(_ name: String, meetingLimit: Int, creatureCount: Int) -> Run {
        .init(name, configuration: .init(meetingLimit: meetingLimit, creatureCount: creatureCount,
                                        faded: .faded, empty: .empty),
             checking: [.TypeOK, .SumMet], deadlock: nil)
    }
}
