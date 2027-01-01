import SwiftTLA

/// The declarations SwiftTLA links by default for model expansion and formal export.
public enum TLAStandardLibrary {
    /// The compiler and the gate get the same declarations from the library macro.
    package static var authoredLibraries: [String] {
        linked.map { "@TLALibrary " + $0.tlaSource }
    }

    public static var linked: [any TLALinked.Type] {
        [FunctionOperators.self, ZeroBasedSequenceOperators.self, CollectionOperators.self, FoldOperators.self]
    }
}
