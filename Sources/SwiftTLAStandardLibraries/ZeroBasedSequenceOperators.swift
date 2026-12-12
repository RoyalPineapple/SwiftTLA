import SwiftTLA
import SwiftTLADeclarations

/// Operations on the zero-based sequence values stored by a typed model.
@TLALibrary
public enum ZeroBasedSequenceOperators {
    public static func length<Element>(of sequence: ZeroBasedSequence<Element>) -> Int {
        sequence.count
    }
}
