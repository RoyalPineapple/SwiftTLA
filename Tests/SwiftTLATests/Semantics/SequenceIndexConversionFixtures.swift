import SwiftTLA
import SwiftTLAMacros

/// A zero-based sequence field beside a one-based array field. `rotate` and `reverse` rotate the zero-based
/// field; `one` is never written, so the tests can see that a write of `zero` leaves it alone.
@TLAModel
struct AuthoredSequenceStorageModel {
    typealias Offsets = ZeroBasedSequence<Int>

    private(set) var zero: Offsets = ZeroBasedSequence<Int>([3, 1, 3])
    private(set) var one: [Int] = [3, 1, 3]
    private(set) var marked: Bool = #anyOf(Set([false, true]))

    static var initial: Self { .init(zero: ZeroBasedSequence<Int>([3, 1, 3]), one: [3, 1, 3], marked: false) }

    @Action mutating func rotate() {
        zero = ZeroBasedSequenceOperators.rotation(of: zero, leftBy: 1)
    }

    @Action mutating func reverse() {
        zero = ZeroBasedSequenceOperators.rotation(of: zero, leftBy: -1)
    }

    // The rotation adds `Int.max` to an index, which overflows and stops the program.
    @Action mutating func overflowingRotation() {
        zero = ZeroBasedSequenceOperators.rotation(of: zero, leftBy: Int.max)
    }

    @Action mutating func mark() { marked = true }
}
