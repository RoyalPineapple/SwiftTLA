import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum APSpanningChecks {
    package typealias Run = PortCheck<APSpanningModel.Machine>

    package static var scenarios: [Run] {
        get throws {
            [
                .init("APspanning", configuration: .init(
                    processes: [.p1, .p2, .p3], noParent: .noParent, root: .p1,
                    neighbors: TotalMap([.p1: [.p2], .p2: [.p1, .p3], .p3: [.p2]])),
                    checking: [.TypeOK], behavior: .initialAndNext),
                .init("TwoPeers", configuration: .init(processes: [.east, .west], noParent: .unset, root: .west,
                    neighbors: TotalMap([.east: [.west], .west: [.east]])), checking: [.TypeOK], behavior: .initialAndNext),
                // Must-fail check for the rewritten TypeOK: upstream requires <<i, prnt[i]>> \in nbrs.
                // NoPrntFact does not require nbrs to be symmetric. Here hub sends to left, left adopts
                // prnt = hub, and <<left, hub>> is not in nbrs, so upstream TypeOK is false.
                .init("OneWayLinks", configuration: .init(processes: [.hub, .left, .right], noParent: .unset, root: .hub,
                    neighbors: TotalMap([.hub: [.left, .right], .left: [], .right: []])),
                    checking: [], expectingViolations: [.TypeOK], behavior: .initialAndNext)
            ]
        }
    }
}
