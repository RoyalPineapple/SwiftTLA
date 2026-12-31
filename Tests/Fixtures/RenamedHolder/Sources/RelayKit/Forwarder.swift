import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct Forwarder<M: Model> {
    @Owned public private(set) var receiver: M
    public private(set) var recorded = false

    @Process private mutating func record() async throws {
        try await mark()
    }

    @Step private mutating func mark() throws {
        recorded = true
    }
}
