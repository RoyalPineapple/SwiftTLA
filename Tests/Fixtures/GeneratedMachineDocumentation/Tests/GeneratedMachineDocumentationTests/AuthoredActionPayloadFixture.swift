import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SubmissionModel {
    struct State { var lastAttempt = 0 }

    enum Action: Hashable, Sendable {
        enum Kind: String, CaseIterable { case read, write }

        struct Request: Hashable, Sendable {
            var kind: Kind
            var attempt: Int
        }

        @TLAName("Submit") case submit(request: Request)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.submit, over: Set<Action.Request>([
                Action.Request(kind: .read, attempt: 7),
                Action.Request(kind: .write, attempt: 7)
            ])) { request in
                state.lastAttempt.set(request.attempt)
            }
        }
    }
}
