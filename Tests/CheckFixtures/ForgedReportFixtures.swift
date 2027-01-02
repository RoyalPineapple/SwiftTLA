import SwiftTLA
import SwiftTLAMacros

/// Reaches `limit + 1`, so `small` fails for every limit.
@TLAModel
struct Leak {
    let limit: Int
    private(set) var count = 0
    @Action mutating func grow() throws {
        try #when(count <= limit)
        count += 1
    }
    @Invariant var small: Bool { count <= limit }
}
