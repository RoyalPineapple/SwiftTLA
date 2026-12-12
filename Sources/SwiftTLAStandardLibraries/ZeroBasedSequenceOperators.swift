import SwiftTLA
import SwiftTLADeclarations

/// Operations on the zero-based sequence values stored by a typed model.
@TLALibrary
public enum ZeroBasedSequenceOperators {
    public static func length<Element>(of sequence: ZeroBasedSequence<Element>) -> Int {
        sequence.count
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
