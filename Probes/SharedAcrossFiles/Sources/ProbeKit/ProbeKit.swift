/// A library: a namespace of formal helper functions declared outside any model.
public protocol TLALibraryDeclaration { static var _tlaSource: String { get } }
/// A shared struct or enum that several models use in their state.
public protocol TLASharedType { static var _tlaSource: String { get } }

@attached(member, names: named(_tlaSource))
@attached(extension, conformances: TLALibraryDeclaration)
public macro TLALibrary() = #externalMacro(module: "ProbeMacros", type: "SourceCarryingMacro")

@attached(member, names: named(_tlaSource))
@attached(extension, conformances: TLASharedType)
public macro TLAShared() = #externalMacro(module: "ProbeMacros", type: "SourceCarryingMacro")

/// Option 1 without linking: the model macro that cannot see the library.
@attached(member, names: arbitrary)
public macro SignatureOnlyModel() = #externalMacro(module: "ProbeMacros", type: "SignatureOnlyModelMacro")

/// The refinement mapping's same-type form, as in `GeneratedModelComposition.swift`: Swift accepts it
/// only when the abstract field and the concrete expression have the SAME Swift type.
public struct StateMapping<Abstract>: Sendable {
    public let field: String
}

public func Map<Abstract, Value>(_ target: KeyPath<Abstract, Value>, from source: Value) -> StateMapping<Abstract> {
    StateMapping(field: "\(target)")
}

@freestanding(declaration, names: named(TLAModel))
public macro DeclareModelMacro() = #externalMacro(module: "ProbeMacros", type: "MacroDeclarationMacro")
