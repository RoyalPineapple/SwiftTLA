import SwiftTLA
import SwiftTLADeclarations

/// Operations on the zero-based sequence values stored by a typed model.
@TLALibrary
public enum ZeroBasedSequenceOperators {
    @_TLARecordValue
    public struct Rotation<Element: TLAValueType>: Hashable, Sendable {
        public let shift: Int
        public let seq: ZeroBasedSequence<Element>
    }

    public static func length<Element>(of sequence: ZeroBasedSequence<Element>) -> Int {
        sequence.count
    }

    /// Rotate left by a signed shift, keeping the zero-based domain and every occurrence.
    public static func rotation<Element: Hashable>(
        of sequence: ZeroBasedSequence<Element>, leftBy shift: Int
    ) -> ZeroBasedSequence<Element> {
        ZeroBasedSequence<Element>(uniqueKeysWithValues: sequence.keys.map { index in
            (index, sequence[wrappedIndex(index, shift, sequence.count)]!)
        })
    }

    private static func wrappedIndex(_ index: Int, _ shift: Int, _ count: Int) -> Int {
        let remainder = (index + shift) % count
        return remainder < 0 ? remainder + count : remainder
    }

    /// Compare the first differing elements. If one sequence is a prefix, compare their lengths.
    public static func lexicographicallyPrecedesOrEquals(
        _ left: ZeroBasedSequence<Int>, _ right: ZeroBasedSequence<Int>
    ) -> Bool {
        isLexLeq(left, right, 0)
    }

    private static func isLexLeq(_ left: ZeroBasedSequence<Int>, _ right: ZeroBasedSequence<Int>, _ index: Int) -> Bool {
        index == left.count || index == right.count
            ? left.count <= right.count
            : (left[index]! < right[index]! ? true
                : (left[index]! > right[index]! ? false : isLexLeq(left, right, index + 1)))
    }
}
