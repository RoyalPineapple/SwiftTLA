import SwiftTLA
import SwiftTLAMacros

/// A fair one-step target: `value` moves once from 0 to the configured `N`. A link binds only `N`, so the
/// linking module declares the other three configuration inputs as its own constants.
@TLAModel
struct LinkedFrameTarget {
    let N: Int
    let enabled: Bool
    let allowedValues: Set<Int>
    let minimum: Int

    private(set) var value = 0

    @Fair @Action mutating func advance() throws {
        try #when(value == 0 && enabled && allowedValues.contains(N) && minimum < N)
        value = N
    }
}
