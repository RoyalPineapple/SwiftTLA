import SwiftTLA
import SwiftSyntax
import SwiftParser
import Foundation

/// One enum declaration shared by source parsing and type resolution.
package struct SourceEnum: Sendable {
    package let typeName: String
    package let cases: [(name: String, value: TLAValue)]
    package let finiteValues: [TLAValue]
    package let isFiniteDomain: Bool
    package var ownsSetIdentity = false
    package let supportsOptional: Bool

    package init(typeName: String, cases: [(name: String, value: TLAValue)] = [],
                 finiteValues: [TLAValue]? = nil, isFiniteDomain: Bool = false, supportsOptional: Bool = false) {
        self.typeName = typeName
        self.cases = cases
        self.finiteValues = finiteValues ?? cases.map(\.value)
        self.isFiniteDomain = isFiniteDomain
        self.supportsOptional = supportsOptional
    }

    package var stringRawValues: [(TLAValue, String)]? {
        var result: [(TLAValue, String)] = []
        for entry in cases {
            switch entry.value {
            case .string(let raw), .constant(let raw): result.append((entry.value, raw))
            default: return nil
            }
        }
        return result.isEmpty ? nil : result
    }

    package func value(named name: String) -> TLAValue? {
        cases.first { $0.name == name }?.value
    }
}

package struct SourceTypeMetadata: Sendable {
    package let aliases: [String: TypeSyntax]
    package let structs: [String: StructDeclSyntax]
    package let enums: [SourceEnum]
    /// The enums whose cases carry payloads, by name.
    package let variants: [String: SourceVariantEnum]
    package let actionNamespace: String?
    /// The model's type parameters, such as `Key` in `enum Closure<Key: Hashable & Sendable>`.
    package let typeParameters: [String]
    package init(aliases: [String: TypeSyntax] = [:],
                 structs: [String: StructDeclSyntax] = [:], enums: [SourceEnum] = [], actionNamespace: String? = nil,
                 typeParameters: [String] = [], variants: [String: SourceVariantEnum] = [:]) {
        self.aliases = aliases
        self.structs = structs
        self.enums = enums
        self.variants = variants
        self.actionNamespace = actionNamespace
        self.typeParameters = typeParameters
    }
}

/// One source type owns both its execution representation and checked-view contract.
private struct ResolvedSourceType {
    let type: CompiledValueType
    let view: FormalValueShape
    /// The author's Swift spelling, with typealiases expanded.
    let authored: AuthoredSwiftType
}

/// Resolves each source spelling and its dependencies once within an expansion stage.
package final class SourceTypeResolver {
    package private(set) var enums: CompiledEnums
    private var namedDomains: [String: Set<CompiledValue>] { enums.domains }
    private let metadata: SourceTypeMetadata
    private let nominalNames: [String: [String]]
    private var types: [String: ResolvedSourceType] = [:]

    package init(metadata: SourceTypeMetadata = .init()) {
        var cases: [String: [(name: String, value: CompiledValue)]] = [:]
        for declaration in metadata.enums {
            let members = declaration.cases.map { (name: $0.name, value: CompiledValue(formal: $0.value)) }
            cases[declaration.typeName] = members
            if declaration.supportsOptional {
                cases[declaration.typeName + "?"] = [("$nil", .string("none"))] + members
            }
        }
        enums = CompiledEnums(cases: cases)
        self.metadata = metadata
        let names = Set(metadata.enums.map(\.typeName)).union(metadata.structs.keys).union(metadata.variants.keys)
        var nominalNames = Dictionary(grouping: names) { TokenSyntax.identifier($0).sourceIdentifierName }
        for (name, declaration) in metadata.structs {
            let qualified = Self.qualifiedName(of: declaration)
            if qualified != name { nominalNames[qualified, default: []].append(name) }
        }
        self.nominalNames = nominalNames
        enums = CompiledEnums(cases: cases, variants: resolvedVariants())
    }

    /// Why each variant the model declares cannot be a model value, reported where the model uses it.
    private var variantDiagnostics: [String: CompilationDiagnostic] = [:]

    /// The payload types of each variant. A payload that names the variant itself, or another variant, is
    /// `.named`: the table resolves it, so a recursive type is a finite tree of types.
    private func resolvedVariants() -> [String: CompiledVariantType] {
        var variants: [String: CompiledVariantType] = [:]
        for (name, declaration) in metadata.variants {
            if let problem = declaration.problem {
                variantDiagnostics[name] = CompiledValueType.diagnostic("types.\(name)", "\(name): \(problem)")
                continue
            }
            do {
                variants[name] = CompiledVariantType(name: name, cases: try declaration.cases.map { item in
                    CompiledVariantCase(name: item.name, labels: item.labels,
                        payload: try item.payload.map { try resolveType($0, resolving: []).type })
                })
            } catch let diagnostic as CompilationDiagnostic {
                variantDiagnostics[name] = diagnostic
            } catch {
                variantDiagnostics[name] = CompiledValueType.diagnostic("types.\(name)", "\(error)")
            }
        }
        return variants
    }

    package static func qualifiedName(of declaration: some NamedDeclSyntax) -> String {
        var names = [declaration.name.text]
        var ancestor = declaration.parent
        while let node = ancestor {
            if let owner = node.as(StructDeclSyntax.self) { names.append(owner.name.text) }
            else if let owner = node.as(EnumDeclSyntax.self) { names.append(owner.name.text) }
            ancestor = node.parent
        }
        return names.reversed().joined(separator: ".")
    }

    package func resolve(_ source: String) throws -> CompiledValueType {
        try resolveType(source).type
    }

    package func normalizedStateType(_ spelling: String?, resolved: CompiledValueType?)
        -> (spelling: String?, resolved: CompiledValueType?) {
        guard let resolved else { return (spelling, nil) }
        let primitives: [CompiledValueType] = [.int, .bool, .string]
        if primitives.contains(resolved) {
            let canonical = resolved.swiftType
            if (try? resolve(canonical)) == resolved { return (canonical, nil) }
            return (spelling, resolved)
        }
        let needsWitness = spelling == nil || ["Int", "Bool", "String"].contains(spelling ?? "")
        return (spelling, needsWitness ? resolved : nil)
    }

    package func authoredSwiftType(for type: TypeSyntax) throws -> AuthoredSwiftType {
        try resolveType(type, resolving: []).authored
    }

    /// The author's Swift spelling of each field of each record resolved so far, by the record's qualified name.
    package private(set) var authoredRecordFields: [String: [String: AuthoredSwiftType]] = [:]

    package func formalShape(for source: String) throws -> FormalValueShape {
        try resolveType(source).view
    }

    package func resolve(_ type: TypeSyntax) throws -> CompiledValueType {
        guard !type.hasError else {
            throw located(CompiledValueType.diagnostic("type",
                "invalid Swift type syntax: \(type.trimmedDescription)"), at: type)
        }
        return try resolveType(type, resolving: []).type
    }

    private func resolveType(_ source: String) throws -> ResolvedSourceType {
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if let resolved = types[source] { return resolved }
        let syntax = Parser.parse(source: "typealias ResolvedType = \(source)")
        guard !syntax.hasError, syntax.statements.count == 1,
              let declaration = syntax.statements.first?.item.as(TypeAliasDeclSyntax.self) else {
            throw CompiledValueType.diagnostic("type", "invalid Swift type syntax: \(source)")
        }
        let resolved = try resolveType(declaration.initializer.value, resolving: [], sourceLocated: false)
        types[source] = resolved
        return resolved
    }

    private func resolveType(_ type: TypeSyntax, resolving: Set<String>, sourceLocated: Bool = true) throws -> ResolvedSourceType {
        let source = type.trimmedDescription
        var namespace: String?
        if let action = metadata.actionNamespace {
            var parent = type.parent
            while let node = parent {
                if node.as(EnumDeclSyntax.self)?.name.text == action { namespace = action; break }
                parent = node.parent
            }
        }
        let key = namespace.map { $0 + " " + source } ?? source
        if let resolved = types[key] { return resolved }
        do {
            let resolved = try resolveUncached(type, resolving: resolving, sourceLocated: sourceLocated, namespace: namespace)
            types[key] = resolved
            return resolved
        } catch var diagnostic as CompilationDiagnostic {
            if sourceLocated {
                diagnostic.sourceOffset = diagnostic.sourceOffset
                    ?? type.positionAfterSkippingLeadingTrivia.utf8Offset
            }
            throw diagnostic
        }
    }

    private func resolveUncached(_ type: TypeSyntax, resolving: Set<String>, sourceLocated: Bool, namespace: String?) throws -> ResolvedSourceType {
        let source = type.trimmedDescription
        func optional(_ wrapped: ResolvedSourceType) throws -> ResolvedSourceType {
            guard case .named(let name) = wrapped.type,
                  let declaration = metadata.enums.first(where: { $0.typeName == name && $0.supportsOptional }) else {
                throw CompiledValueType.diagnostic("type", "a modeled optional requires a NoneEncodedOptionalElement")
            }
            let identity = name + "?"
            return .init(type: .named(identity), view: .finite(typeName: identity, values: [.string("none")] + declaration.cases.map(\.value)),
                authored: .optional(wrapped.authored))
        }
        if let syntax = type.as(OptionalTypeSyntax.self) {
            return try optional(resolveType(syntax.wrappedType, resolving: resolving, sourceLocated: sourceLocated))
        }
        if let array = type.as(ArrayTypeSyntax.self) {
            let element = try resolveType(array.element, resolving: resolving, sourceLocated: sourceLocated)
            return .init(type: .array(element.type), view: .sequence(element.view), authored: .array(element.authored))
        }
        if let dictionary = type.as(DictionaryTypeSyntax.self) {
            let key = try resolveType(dictionary.key, resolving: resolving, sourceLocated: sourceLocated)
            let value = try resolveType(dictionary.value, resolving: resolving, sourceLocated: sourceLocated)
            return .init(type: .dictionary(key.type, value.type), view: .function(key: key.view, value: value.view),
                authored: .swiftDictionary(key.authored, value.authored))
        }
        let name: String
        let arguments: GenericArgumentClauseSyntax?
        if let reference = type.as(IdentifierTypeSyntax.self) {
            name = reference.name.sourceIdentifierName
            arguments = reference.genericArgumentClause
            if metadata.typeParameters.contains(name) {
                guard arguments == nil else {
                    throw CompiledValueType.diagnostic("types.\(name)", "a type parameter does not accept generic arguments")
                }
                return .init(type: .parameter(name), view: .unsupported("type parameter \(name)"), authored: .parameter(name))
            }
            if arguments == nil, let namespace, nominalNames[namespace + "." + name] != nil {
                return try named(type, resolving: resolving, lookup: namespace + "." + name)
            }
            if arguments == nil, let alias = metadata.aliases[name] {
                guard !resolving.contains(name) else {
                    throw CompiledValueType.diagnostic("aliases.\(name)", "cyclic type alias")
                }
                return try resolveType(alias, resolving: resolving.union([name]))
            }
            if nominalNames[name] != nil {
                guard arguments == nil else {
                    throw CompiledValueType.diagnostic("types.\(name)",
                        "declared nominal type does not accept generic arguments")
                }
                return try named(type, resolving: resolving)
            }
        } else if let member = type.as(MemberTypeSyntax.self),
                  ["Swift", "SwiftTLA"].contains(member.baseType.trimmedDescription) {
            name = member.name.sourceIdentifierName
            arguments = member.genericArgumentClause
        } else if let member = type.as(MemberTypeSyntax.self) {
            guard member.genericArgumentClause == nil else {
                throw CompiledValueType.diagnostic("types.\(member.name.sourceIdentifierName)",
                    "generic arguments require a supported type constructor")
            }
            return try named(type, resolving: resolving)
        } else {
            throw CompiledValueType.diagnostic("type", "unsupported Swift type syntax: \(source)")
        }
        func resolveArguments(expecting count: Int) throws -> [ResolvedSourceType] {
            let supplied = arguments?.arguments.count ?? 0
            guard supplied == count else {
                throw CompiledValueType.diagnostic("types.\(name)",
                    "expected \(count) generic arguments, received \(supplied)")
            }
            return try arguments?.arguments.map { argument in
                guard let type = argument.argument.as(TypeSyntax.self) else {
                    let diagnostic = CompiledValueType.diagnostic("types.\(name)",
                        "generic arguments must be types")
                    throw sourceLocated ? located(diagnostic, at: argument) : diagnostic
                }
                return try resolveType(type, resolving: resolving, sourceLocated: sourceLocated)
            } ?? []
        }
        switch name {
        case "TLAValue":
            throw CompiledValueType.diagnostic("type", "raw TLAValue is a formal-engine value, not a generated Swift state type")
        case "Int", "Bool", "String", "FormalString", "_NativeString":
            _ = try resolveArguments(expecting: 0)
            switch name {
            case "Int": return .init(type: .int, view: .integer, authored: .int)
            case "Bool": return .init(type: .bool, view: .boolean, authored: .bool)
            case "String": return .init(type: .string, view: .string, authored: .swiftString)
            default: return .init(type: .string, view: .string, authored: .formalString)
            }
        case "Optional": return try optional(resolveArguments(expecting: 1)[0])
        case "Set", "SetExpr", "FormalSet":
            let element = try resolveArguments(expecting: 1)[0]
            let authored: AuthoredSwiftType = switch name {
            case "Set": .swiftSet(element.authored)
            case "FormalSet": .formalSet(element.authored)
            default: .builder(name)
            }
            return .init(type: .set(element.type), view: .set(element.view), authored: authored)
        case "Array", "TupleExpr":
            let element = try resolveArguments(expecting: 1)[0]
            return .init(type: .array(element.type), view: .sequence(element.view),
                authored: name == "Array" ? .array(element.authored) : .builder(name))
        case "ZeroBasedSequence":
            let element = try resolveArguments(expecting: 1)[0]
            return .init(type: .dictionary(.int, element.type), view: .unsupported(source),
                authored: .zeroBasedSequence(element.authored))
        case "Function", "Dictionary", "FormalDictionary", "FunctionExpr", "PartialFunction":
            let parts = try resolveArguments(expecting: 2)
            let view: FormalValueShape = name == "Function"
                ? .unsupported("total Function view")
                : .function(key: parts[0].view, value: parts[1].view)
            let authored: AuthoredSwiftType = switch name {
            case "Dictionary": .swiftDictionary(parts[0].authored, parts[1].authored)
            case "FormalDictionary": .formalDictionary(parts[0].authored, parts[1].authored)
            default: .builder(name)
            }
            return .init(type: .dictionary(parts[0].type, parts[1].type), view: view, authored: authored)
        case "Pair":
            let parts = try resolveArguments(expecting: 2)
            return .init(type: .tuple(parts.map(\.type)), view: .tuple(parts.map(\.view)), authored: .tuple(parts.map(\.authored)))
        case "Triple":
            let parts = try resolveArguments(expecting: 3)
            return .init(type: .tuple(parts.map(\.type)), view: .tuple(parts.map(\.view)), authored: .tuple(parts.map(\.authored)))
        case "Quadruple":
            let parts = try resolveArguments(expecting: 4)
            return .init(type: .tuple(parts.map(\.type)), view: .tuple(parts.map(\.view)), authored: .tuple(parts.map(\.authored)))
        case "Quintuple":
            let parts = try resolveArguments(expecting: 5)
            return .init(type: .tuple(parts.map(\.type)), view: .tuple(parts.map(\.view)), authored: .tuple(parts.map(\.authored)))
        case "OneOf":
            let parts = try resolveArguments(expecting: 2)
            return .init(type: try CompiledValueType.preservingUnion(parts[0].type, parts[1].type, namedDomains: namedDomains),
                view: .union(parts[0].view, parts[1].view), authored: .oneOf(parts[0].authored, parts[1].authored))
        default:
            guard arguments == nil else {
                throw CompiledValueType.diagnostic("types.\(name)",
                    "generic arguments require a supported type constructor")
            }
            return try named(type, resolving: resolving)
        }
    }

    private func named(_ type: TypeSyntax, resolving: Set<String>, lookup: String? = nil) throws -> ResolvedSourceType {
        let source = type.trimmedDescription
        let identity = lookup ?? TokenSyntax.identifier(source).sourceIdentifierName
        let declarations = nominalNames[identity, default: []]
        guard declarations.count <= 1 else {
            throw CompiledValueType.diagnostic("types.\(identity)", "multiple declarations have the same Swift identifier")
        }
        guard let name = declarations.first else {
            throw CompiledValueType.diagnostic("types.\(identity)",
                "unregistered Swift type \(source)")
        }
        if let declaration = metadata.structs[name] {
            let identity = "struct:\(name)"
            guard !resolving.contains(identity) else {
                throw CompiledValueType.diagnostic("types.\(name)", "recursive Swift record requires a finite nonrecursive field shape")
            }
            guard declaration.genericParameterClause == nil else {
                throw located(CompiledValueType.diagnostic("types.\(name)",
                    "generic Swift records require resolved type arguments"), at: declaration.name)
            }
            var fields: [CompiledFieldType] = []
            var views: [FormalValueShape.Field] = []
            var authoredFields: [String: AuthoredSwiftType] = [:]
            for member in declaration.memberBlock.members {
                if let initializer = member.decl.as(InitializerDeclSyntax.self) {
                    throw located(CompiledValueType.diagnostic("types.\(name)",
                        "custom Swift record initializers require a compiled implementation"), at: initializer)
                }
                guard let variable = member.decl.as(VariableDeclSyntax.self),
                      !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }) else { continue }
                guard variable.attributes.isEmpty, !variable.modifiers.contains(where: { $0.name.text == "lazy" }) else {
                    throw located(CompiledValueType.diagnostic("types.\(name)",
                        "model record fields cannot use property wrappers, attributes, or lazy storage"), at: variable)
                }
                for binding in variable.bindings {
                    guard let field = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                          let annotation = binding.typeAnnotation?.type,
                          binding.accessorBlock == nil else {
                        throw located(CompiledValueType.diagnostic("types.\(name)",
                            "model record fields must be stored properties with explicit Swift types"), at: binding.pattern)
                    }
                    guard !fields.contains(where: { $0.name == field }) else {
                        throw located(CompiledValueType.diagnostic("types.\(name).\(field)",
                            "duplicate Swift record field"), at: binding.pattern)
                    }
                    let value: ResolvedSourceType
                    do {
                        value = try resolveType(annotation, resolving: resolving.union([identity]))
                    } catch var diagnostic as CompilationDiagnostic {
                        diagnostic.sourceOffset = diagnostic.sourceOffset
                            ?? binding.pattern.positionAfterSkippingLeadingTrivia.utf8Offset
                        throw diagnostic
                    }
                    var pending = [value.type]
                    while let component = pending.popLast() {
                        if case .named(let typeName) = component, enums.cases[typeName] == nil,
                           metadata.variants[typeName] == nil {
                            throw located(CompiledValueType.diagnostic("types.\(name).\(field)",
                                "unresolved Swift field type \(typeName)"), at: binding.pattern)
                        }
                        guard component != .unknown else {
                            throw located(CompiledValueType.unresolvedDiagnostic(component,
                                at: "types.\(name).\(field)"), at: binding.pattern)
                        }
                        pending.append(contentsOf: component.components)
                    }
                    fields.append(.init(name: field, type: value.type))
                    authoredFields[field] = value.authored
                    views.append(.init(name: field, shape: value.view))
                }
            }
            let qualified = Self.qualifiedName(of: declaration)
            authoredRecordFields[qualified] = authoredFields
            return .init(type: .nominalRecord(qualified, fields), view: .record(views), authored: .nominal(qualified))
        }
        if let diagnostic = variantDiagnostics[name] { throw diagnostic }
        let view: FormalValueShape
        if let declaration = metadata.enums.first(where: { $0.typeName == name && $0.isFiniteDomain }) {
            var values = declaration.finiteValues
            if Set(declaration.cases.map(\.value)).count < declaration.cases.count {
                // Normalized aliases denote one finite-view member.
                var seen: Set<TLAValue> = []
                values = values.filter { seen.insert($0).inserted }
            }
            view = .finite(typeName: identity, values: values)
        } else {
            view = .unsupported(name)
        }
        return .init(type: .named(name), view: view, authored: .nominal(name))
    }

    private func located(_ diagnostic: CompilationDiagnostic, at source: some SyntaxProtocol) -> CompilationDiagnostic {
        var diagnostic = diagnostic
        diagnostic.sourceOffset = source.positionAfterSkippingLeadingTrivia.utf8Offset
        return diagnostic
    }
}

extension SourceTypeResolver {
    package func resolve(in compilation: CompiledSpecification) throws -> CompiledTypeInputs {
        let namedDomains = self.namedDomains
        let formalNames = Dictionary(uniqueKeysWithValues: namedDomains.keys.map {
            ($0, TokenSyntax.identifier($0).sourceIdentifierName)
        })
        return try CompiledTypeInputs(compilation: compilation,
            types: CompiledTypeContext(enums: enums, formalNames: formalNames),
            resolveSourceType: resolve)
    }
}
