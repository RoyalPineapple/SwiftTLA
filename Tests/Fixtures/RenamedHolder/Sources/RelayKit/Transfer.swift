import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct ExchangeOnce<M: Model> {
    @Owned public private(set) var receiver: M
    public let request: M.Input
    public private(set) var observedResults: [M.Reply] = []

    @Process private mutating func relay() async throws {
        try await deliver()
    }

    @Step private mutating func deliver() throws(Refusal) {
        let reply = try receiver.step(request)
        observedResults.append(reply)
    }
}
