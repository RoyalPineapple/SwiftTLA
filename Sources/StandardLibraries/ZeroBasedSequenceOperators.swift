import SwiftTLA
import SwiftTLADeclarations

/// Operations on zero-based sequences, as in the upstream `ZSequences` TLA+ module.
///
/// A zero-based sequence is a dictionary whose keys are `0..<count`: the same value as a
/// TLA+ function over `0..n-1`. Applying an operation to a dictionary with a gap in its keys
/// reads a key that isn't there, which traps here and is outside the function's domain in TLA+.
@TLALibrary
public enum ZeroBasedSequenceOperators {
    @_TLARecordValue
    public struct Rotation<Element: TLAValueType & Hashable>: Hashable, Sendable {
        public let shift: Int
        public let seq: [Int: Element]
    }

    public static func length<Element>(of sequence: [Int: Element]) -> Int {
        sequence.count
    }

    /// Rotate left by a signed shift, keeping the zero-based domain and every occurrence.
    public static func rotation<Element: Hashable>(
        of sequence: [Int: Element], leftBy shift: Int
    ) -> [Int: Element] {
        Dictionary(uniqueKeysWithValues: sequence.keys.map { index in
            (index, sequence[wrappedIndex(index, shift, sequence.count)]!)
        })
    }

    private static func wrappedIndex(_ index: Int, _ shift: Int, _ count: Int) -> Int {
        let remainder = (index + shift) % count
        return remainder < 0 ? remainder + count : remainder
    }

    /// Compare the first differing elements. If one sequence is a prefix, compare their lengths.
    public static func lexicographicallyPrecedesOrEquals(
        _ left: [Int: Int], _ right: [Int: Int]
    ) -> Bool {
        isLexLeq(left, right, 0)
    }

    private static func isLexLeq(_ left: [Int: Int], _ right: [Int: Int], _ index: Int) -> Bool {
        index == left.count || index == right.count
            ? left.count <= right.count
            : (left[index]! < right[index]! ? true
                : (left[index]! > right[index]! ? false : isLexLeq(left, right, index + 1)))
    }
}
