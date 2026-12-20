import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BoundedFIFOChecks {
    package typealias Run = PortCheck<BoundedFIFOModel.Machine>

    package static let upstream = bounded("Upstream", messages: [.m1, .m2, .m3], queueLimit: 3)
    package static let oneMessage = bounded("OneMessage", messages: [.m1], queueLimit: 1)
    package static let apmcInnerFIFO = unbounded("APMCInnerFIFO", messages: [.ap1, .ap2, .ap3], queueLimit: 3)
    package static let oneAPMessage = unbounded("OneAPMessage", messages: [.ap1], queueLimit: 1)
    package static let scenarios = [upstream, apmcInnerFIFO, oneMessage, oneAPMessage]

    private static func bounded(_ name: String, messages: Set<BoundedFIFOModel.Datum>, queueLimit: Int) -> Run {
        .init(name, configuration: .init(messages: messages, constrainQueue: true, queueLimit: queueLimit),
             checking: [.TypeInvariant])
    }

    private static func unbounded(_ name: String, messages: Set<BoundedFIFOModel.Datum>, queueLimit: Int) -> Run {
        .init(name, configuration: .init(messages: messages, constrainQueue: false, queueLimit: queueLimit),
             checking: [], expectingViolations: [.ChannelTypeInvariants], checkingMode: .decisiveCounterexample)
    }
}
