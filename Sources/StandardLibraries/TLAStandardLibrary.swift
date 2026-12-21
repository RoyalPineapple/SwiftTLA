import SwiftTLA

/// The declarations SwiftTLA links by default for model expansion and formal export.
public enum TLAStandardLibrary {
    /// The compiler and the gate get the same declarations from the library macro.
    /// Formal modules do not supply authored Swift helpers.
    package static var authoredLibraries: [String] {
        linked.compactMap { declaration in
            guard case .librarySource(let source) = declaration.tlaLinkage else { return nil }
            return "@TLALibrary " + source
        }
    }

    public static var linked: [any TLALinked.Type] {
        [
            Folds.self, FunctionsModule.self, ZSequences.self,
            FunctionOperators.self, ZeroBasedSequenceOperators.self, CollectionOperators.self, FoldOperators.self
        ]
    }
}
