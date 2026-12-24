import SwiftTLA
import SwiftTLAMacros

/// Case H. Two owned members with processes, and a holder action of its own (so the holder has an own part):
/// does each in-place turn reach the right member box? The second member's handler refuses until opened.
@TLAModel
public struct HWorker {
    @Outputs public enum Output: Hashable, Sendable { case worked }
    public private(set) var n = 0

    @Process private static func run() async throws {
        try await work()
    }

    @Step private mutating func work() {
        n += 1
        outputs.worked()
    }
}

@TLAModel
public struct HHolder {
    @Owned public private(set) var a = HWorker()
    @Owned public private(set) var b = HWorker()
    public private(set) var open = false
    public private(set) var fromA = 0
    public private(set) var fromB = 0

    public init() {}

    @Action public mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.a)
    private mutating func aDone(_ output: HWorker.Output) {
        fromA += 1
    }

    @Outputs(of: \Self.b)
    private mutating func bDone(_ output: HWorker.Output) throws {
        try #when(open)
        fromB += 1
    }

    @Invariant public var aInSync: Bool { a.n == fromA }
    @Invariant public var bInSync: Bool { b.n == fromB }
}
