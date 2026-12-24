import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BPConProofChecks {
    package typealias Run = PortCheck<BPConProofModel.Machine>

    /// The published BPConProof.cfg. Upstream publishes no result: the fake acceptor can forge 2,316 messages and
    /// `bmsgs` may hold any subset of them, so neither TLC nor this check is expected to finish.
    package static var published: Run {
        get throws {
            .init("published",
                  configuration: .init(values: [.one, .two], acceptors: [.a1, .a2, .a3], fakeAcceptors: [.fa1],
                                       byzQuorums: [[.a1, .a2, .fa1], [.a1, .a3, .fa1], [.a2, .a3, .fa1], [.a1, .a2, .a3]],
                                       weakQuorums: [[.a1, .fa1], [.a2, .fa1], [.a3, .fa1], [.a1, .a2], [.a1, .a3], [.a2, .a3]],
                                       ballots: [0, 1, 2]),
                  checking: [.Inv])
        }
    }

    /// Not upstream's: one value and one ballot, so that the fake acceptor can forge only 10 messages.
    package static var forgerSmall: Run {
        get throws {
            .init("BPConProof_forger_small",
                  configuration: .init(values: [.one], acceptors: [.a1, .a2, .a3], fakeAcceptors: [.fa1],
                                       byzQuorums: [[.a1, .a2, .fa1], [.a1, .a3, .fa1], [.a2, .a3, .fa1], [.a1, .a2, .a3]],
                                       weakQuorums: [[.a1, .fa1], [.a2, .fa1], [.a3, .fa1], [.a1, .a2], [.a1, .a3], [.a2, .a3]],
                                       ballots: [0]),
                  checking: [.Inv])
        }
    }

    /// Not upstream's: no fake acceptor, two values and two ballots; majorities of the real acceptors are the quorums.
    package static var honestSmall: Run {
        get throws {
            .init("BPConProof_honest_small",
                  configuration: .init(values: [.one, .two], acceptors: [.a1, .a2, .a3], fakeAcceptors: [],
                                       byzQuorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3], [.a1, .a2, .a3]],
                                       weakQuorums: [[.a1], [.a2], [.a3]],
                                       ballots: [0, 1]),
                  checking: [.Inv])
        }
    }
}
