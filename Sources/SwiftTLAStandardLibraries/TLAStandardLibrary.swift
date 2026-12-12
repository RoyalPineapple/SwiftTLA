import SwiftTLA

/// The declarations SwiftTLA links by default for model expansion and formal export.
public enum TLAStandardLibrary {
    public static var linked: [any TLALinked.Type] {
        [
            Folds.self, FunctionsModule.self, ZSequences.self,
            FunctionOperators.self, ZeroBasedSequenceOperators.self, CollectionOperators.self, FoldOperators.self
        ]
    }
}
