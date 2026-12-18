import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SubmissionModel {
    enum Kind: String, CaseIterable { case read, write }

    struct Request: Hashable, Sendable {
        var kind: Kind
        var attempt: Int
    }

    private(set) var lastAttempt = 0
    var requests: Set<Request> {
        Set<Request>([Request(kind: .read, attempt: 7), Request(kind: .write, attempt: 7)])
    }

    @TLAName("Submit") @Action mutating func submit(@In(\Self.requests) request: Request) {
        lastAttempt = request.attempt
    }
}
