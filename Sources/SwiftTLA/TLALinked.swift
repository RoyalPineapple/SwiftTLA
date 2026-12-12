/// A declaration a model plugin links, so the models it expands can name it.
///
/// A plugin lists its linked declarations (`ModelExpansion.linked`). Each entry carries the Swift name that models
/// use for it and either its formal module or its declaration source.
public protocol TLALinked: SendableMetatype {
    /// The Swift name a model uses for the declaration, such as `Folds` in `Import(Folds.module)`.
    static var tlaSwiftName: String { get }
    static var tlaLinkage: TLALinkage { get }
}

/// What a linked declaration gives the models that name it.
public enum TLALinkage: Sendable {
    /// A formal-core module built with `TLASpec`: SwiftTLA's standard modules and imported upstream TLA+ modules.
    case formalModule(TLASpec)
    /// The declaration's own syntax, without trivia: a `@TLAShared` struct or enum.
    case source(String)
    /// A namespace of authored helper functions for the model compiler.
    case librarySource(String)
}

/// The formal modules SwiftTLA ships. Every model plugin links them.
public enum TLAStandardLibrary {
    public static var linked: [any TLALinked.Type] { [Folds.self, FunctionsModule.self, ZSequences.self] }
}

extension Folds: TLALinked {
    public static var tlaSwiftName: String { "Folds" }
    public static var tlaLinkage: TLALinkage { .formalModule(module) }
}

extension FunctionsModule: TLALinked {
    public static var tlaSwiftName: String { "FunctionsModule" }
    public static var tlaLinkage: TLALinkage { .formalModule(module) }
}

extension ZSequences: TLALinked {
    public static var tlaSwiftName: String { "ZSequences" }
    public static var tlaLinkage: TLALinkage { .formalModule(module) }
}
