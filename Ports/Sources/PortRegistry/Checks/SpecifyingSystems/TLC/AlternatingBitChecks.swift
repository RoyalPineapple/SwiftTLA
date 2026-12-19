import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum AlternatingBitChecks {
    package typealias Run = PortCheck<AlternatingBitModel.Machine>

    package static let upstream = run("Upstream", .init(dataValues: [.d1, .d2], messageQueueLimit: 2, acknowledgementQueueLimit: 2))
    package static let singleValue = run("SingleValue", .init(dataValues: [.d2], messageQueueLimit: 1, acknowledgementQueueLimit: 1))

    private static func run(_ name: String, _ configuration: AlternatingBitModel.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.ABTypeInv, .SentLeadsToRcvd, .ABCSpec])
    }
}
