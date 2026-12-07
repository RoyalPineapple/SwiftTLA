import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum RecordFieldAssignmentModel {
    struct Packet: Hashable, Sendable {
        let count: Int
        let ready: Bool
    }

    struct Envelope: Hashable, Sendable {
        let packet: Packet
        let untouched: Int
    }

    struct State {
        var envelope: Envelope
        var savedCount: Int = -1
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RecordFieldAssignment") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                envelope: .value(Envelope(packet: Packet(count: 0, ready: false), untouched: 7)))

            let recordFieldAssignment = Algorithm(label: "RecordFieldAssignment") {
                Do(Action.advance) {
                    let saved = state.envelope
                    Assign(state.envelope.packet.count, to: 1)
                    Assign(state.envelope.packet.count, to: state.envelope.packet.count + 1)
                    Assign(state.envelope.packet.ready, to: true)
                    Assign(state.savedCount, to: saved.packet.count)
                    Stop()
                }
            }
            recordFieldAssignment
            Invariant("Bounded") { state.envelope.packet.count <= 2 }
        }
    }
}
