import SwiftTLA

@attached(member, names: named(defaultValue), named(finiteValues), named(_formalSetIndex), named(equal), named(hash), named(==),
          named(_formalHashInputs), named(_formalHash), named(_formalEqualityClasses), named(_formallyEqual), named(_formalKind),
          named(tlaValue), named(init(formalValue:)))
@attached(extension, conformances: FiniteTLAValueDomain, FormalCollectionElement, _ModelValueEnum, _QueuedValue,
          names: named(_queuedEncode), named(_queuedDecode))
public macro _TLAFiniteEnum() = #externalMacro(module: "SwiftTLADeclarationPlugin", type: "FiniteEnumMacro")

@attached(member, names: named(defaultValue))
public macro _TLAValueEnum() = #externalMacro(module: "SwiftTLADeclarationPlugin", type: "ValueEnumMacro")

@attached(member, names: named(expression))
@attached(extension, conformances: _GeneratedRecordValue, _QueuedValue,
          names: named(_queuedEncode), named(_queuedDecode), named(defaultValue), named(formalValueShape), named(tlaValue),
          named(init), named(_formalRecordFieldName),
          named(_formallyEqual), named(_formalHash), named(equal), named(hash), named(_formalKind), named(==))
public macro _TLARecordValue() = #externalMacro(module: "SwiftTLADeclarationPlugin", type: "RecordValueMacro")

/// The formal value of an enum whose cases carry payloads: a record tagged with the case name. Each case with a
/// payload also gets a symbolic constructor accepting typed payload expressions.
@attached(member, names: arbitrary)
@attached(extension, conformances: TLAValueType, _QueuedValue, names: named(defaultValue), named(tlaValue), named(init),
          named(_queuedEncode), named(_queuedDecode))
public macro _TLAVariantValue() = #externalMacro(module: "SwiftTLADeclarationPlugin", type: "VariantValueMacro")

/// A struct or enum that models in other modules use: declare it once, in a module the models' plugin links
/// (`@TLAModelPlugin(Node.self, ...)`). A model names it as it names its own nested types, and two models that share it
/// map it with `from:` instead of `projecting:`. Its formal value is the one the same declaration has nested in a model.
@attached(member, names: named(_tlaSource), named(expression), named(defaultValue), named(finiteValues),
          named(_formalSetIndex), named(equal), named(hash), named(_formalHashInputs), named(_formalHash),
          named(_formalEqualityClasses), named(_formallyEqual), named(_formalKind), named(tlaValue), named(init(formalValue:)),
          named(==))
@attached(extension, conformances: TLALinked, FiniteTLAValueDomain, FormalCollectionElement, _ModelValueEnum, _GeneratedRecordValue,
          _QueuedValue, names: named(_queuedEncode), named(_queuedDecode), named(tlaSwiftName), named(tlaLinkage),
          named(defaultValue), named(formalValueShape), named(tlaValue),
          named(init), named(_formalRecordFieldName), named(_formallyEqual), named(_formalHash), named(equal), named(hash),
          named(_formalKind), named(==))
public macro TLAShared() = #externalMacro(module: "SwiftTLADeclarationPlugin", type: "SharedTypeMacro")

/// Links an authored namespace of Swift helper functions into a model plugin.
@attached(member, names: arbitrary)
@attached(extension, conformances: TLALinked, names: named(tlaSwiftName), named(tlaLinkage))
public macro TLALibrary() = #externalMacro(module: "SwiftTLADeclarationPlugin", type: "LibraryMacro")
