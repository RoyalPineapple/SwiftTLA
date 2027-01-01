import SwiftTLA
import SwiftTLAMacros

/// An `@Action` parameter whose values read the state. As in TLA+ (`\E n \in 0..count : ...`), they are read in the
/// state the step starts from, the same state the app's call sees: from `count == 2` the step can add 1, 2 or 3.
/// Swift reads no instance member inside an attribute, so the range is a property named by its key path.
@TLAModel
public struct ActionDomainReadingState {
    public private(set) var count = 0

    var amounts: ClosedRange<Int> { 0...count }

    @Action public mutating func add(@In(\Self.amounts) n: Int) throws {
        try #when(count < 3)
        count += n + 1
    }

    @Action public mutating func reset() throws {
        try #when(count >= 3)
        count = 0
    }
}
