import SwiftTLA
import SwiftTLAMacros

/// Two buyers, one seat. A payment can finish after another buyer has started.
@TLAModel
public enum TicketOffice {
    public struct Configuration: Sendable {
        public let reserveFirst: Bool
    }

    public struct State {
        public var pending: Set<Int> = Set<Int>()
        public var booked: Set<Int> = Set<Int>()
    }

    public enum Action: Hashable, Sendable {
        case begin(buyer: Int)
        case approve(buyer: Int)
        case decline(buyer: Int)
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            let buyers = IntRange(1, through: 2)
            Do(Action.Label.begin, over: buyers) { buyer in
                Guard(state.booked.isEmpty)
                Guard(!state.pending.contains(buyer))
                Guard(!config.reserveFirst || state.pending.isEmpty)
                state.pending.set(state.pending.inserting(buyer))
            }
            Do(Action.Label.approve, over: buyers) { buyer in
                Guard(state.pending.contains(buyer))
                state.pending.set(state.pending.removing(buyer))
                state.booked.set(state.booked.inserting(buyer))
            }
            Do(Action.Label.decline, over: buyers) { buyer in
                Guard(state.pending.contains(buyer))
                state.pending.set(state.pending.removing(buyer))
            }

            Invariant("oneSeat") { state.booked.count <= 1 }
        }
    }
}
