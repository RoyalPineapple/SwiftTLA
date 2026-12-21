import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InterleavedModel {
    static let minimum = 0
    private(set) var total: Int
    let limit: Int
    private(set) var stopped = false

    init(limit: Int) {
        self.limit = limit
        total = limit
    }

    @Action mutating func stop() { stopped = true }

    @Invariant var inBounds: Bool { total >= Self.minimum }
}

@TLAModel
struct HiddenCounter {
    let limit: Int
    private var count = 0

    @Action mutating func increment() { count += 1 }

    @Reachable var aboveLimit: Bool { count > limit }
}

@TLAModel
struct FixedStride {
    let stride = 2
    let limit: Int
    private(set) var value = 0

    init(limit: Int) { self.limit = limit }

    @Action mutating func advance() throws {
        try #when(value + stride <= limit)
        value += stride
    }
}
