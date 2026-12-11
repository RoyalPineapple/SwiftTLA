/// The formal modules SwiftTLA ships, keyed by the Swift declaration a model names them with
/// (`Import(Folds.module)`). The model plugin's registry holds these entries; a compiler host
/// that expands models outside the plugin passes the same registry.
public enum TLAStandardLibrary {
    public static let formalModules: [String: TLASpec] = [
        "Folds": Folds.module,
        "FunctionsModule": FunctionsModule.module,
        "ZSequences": ZSequences.module
    ]
}
