/// A formal module or an authored declaration available to the model compiler.
/// Client targets import shared declarations by their ordinary Swift names.
public protocol TLALinked: SendableMetatype {
    /// The Swift name a model uses for the declaration.
    static var tlaSwiftName: String { get }
    static var tlaLinkage: TLALinkage { get }
}

/// A `@TLALibrary` whose authored helpers belong to an existing formal module.
/// The module declares the formal name, parameters, imports and any definitions that remain in the formal core.
public protocol TLAFormalLibrary: SendableMetatype {
    static var module: TLASpec { get }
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
