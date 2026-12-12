import SwiftTLA
import SwiftTLADeclarations

/// Finite collection operations also available in the upstream `Util` module.
@TLALibrary
public enum CollectionOperators {
    public static func intersects<Element: Hashable>(_ left: Set<Element>, _ right: Set<Element>) -> Bool {
        !left.intersection(right).isEmpty
    }

    public static func sequenceToSet<Element: Hashable>(_ sequence: [Element]) -> Set<Element> {
        Swift.Set(sequence)
    }

    public static func isEmpty<Element>(_ sequence: [Element]) -> Bool {
        sequence.isEmpty
    }

    /// The sequence must contain an element. A generated model action reports a checked evaluation failure otherwise.
    public static func last<Element>(_ sequence: [Element]) -> Element {
        sequence[sequence.count - 1]
    }
}
