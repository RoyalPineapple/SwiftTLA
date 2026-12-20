import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum MissionariesAndCannibalsChecks {
    package typealias Run = PortCheck<MissionariesAndCannibalsModel.Machine>

    package static let missionariesAndCannibals = run("MissionariesAndCannibals",
        missionaries: [.m1, .m2, .m3], cannibals: [.c1, .c2, .c3])
    package static let apMissionariesAndCannibals = run("APMissionariesAndCannibals",
        missionaries: [.apM1, .apM2, .apM3], cannibals: [.apC1, .apC2, .apC3])
    package static let pair = run("Pair", missionaries: [.m1], cannibals: [.c1])
    package static let apPair = run("APPair", missionaries: [.apM1], cannibals: [.apC1])
    package static let scenarios = [missionariesAndCannibals, apMissionariesAndCannibals, pair, apPair]

    private static func run(_ name: String, missionaries: Set<MissionariesAndCannibalsModel.Person>,
                            cannibals: Set<MissionariesAndCannibalsModel.Person>) -> Run {
        .init(name, configuration: .init(missionaries: missionaries, cannibals: cannibals),
             checking: [.TypeOK], expectingViolations: [.Solution])
    }
}
