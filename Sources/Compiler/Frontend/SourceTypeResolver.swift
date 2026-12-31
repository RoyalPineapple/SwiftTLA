import struct SwiftTLACheckedModel.Name
import enum SwiftTLAGateCore.Gate
import SwiftTLACompilerSupport
import SwiftTLA
import SwiftSyntax
import SwiftSyntaxBuilder
import Foundation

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
        var nominalNames = Dictionary(grouping: names) { SwiftTLACheckedModel.Name.unescaped($0) }
        for (name, declaration) in metadata.structs {
            let qualified = Self.qualifiedName(of: declaration)
            if qualified != name { nominalNames[qualified, default: []].append(name) }
        }
        for (qualified, name) in metadata.structQualifications where !nominalNames[qualified, default: []].contains(name) {
            nominalNames[qualified, default: []].append(name)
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
                        payload: try item.payload.map { try resolveType($0, resolving: []).type },
                        tag: item.tag, tagField: declaration.tagField)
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

    package struct AuthoredRecord {
        package let declarationName: String
        package let shortName: String
        package let fields: [String: AuthoredSwiftType]
    }

    /// The owning declarations and Swift field spellings for the concrete records resolved so far.
    package private(set) var authoredRecords: [CompiledValueType: AuthoredRecord] = [:]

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
        let syntax: TypeSyntax
        do {
            syntax = try AuthoredSwiftSource.parseType(source)
        } catch {
            throw CompiledValueType.diagnostic("type", "invalid Swift type syntax: \(source). \(error)")
        }
        let resolved = try resolveType(syntax, resolving: [], sourceLocated: false)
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
            if wrapped.type == .int || wrapped.type == .bool {
                let absent = FormalValueShape.finite(typeName: source, values: [.constant("None")])
                return .init(type: .oneOf(.finite([CompiledValueType.missingScalar]), wrapped.type),
                    view: .union(absent, wrapped.view), authored: .optional(wrapped.authored))
            }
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
            if metadata.typeParameters.contains(name) || CompiledValueType.memberIDModel(parameter: name) != nil {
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
                return try named(type, resolving: resolving, lookup: name, arguments: arguments)
            }
        } else if let member = type.as(MemberTypeSyntax.self),
                  ["Swift", "SwiftTLA"].contains(member.baseType.trimmedDescription) {
            let owner = member.baseType.trimmedDescription
            guard metadata.aliases[owner] == nil, nominalNames[owner] == nil, !metadata.typeParameters.contains(owner) else {
                throw CompiledValueType.diagnostic("types.\(source)",
                    "The module qualifier '\(owner)' is shadowed by a local type. Rename that type or use an unambiguous spelling for \(source).")
            }
            name = member.name.sourceIdentifierName
            arguments = member.genericArgumentClause
        } else if let member = type.as(MemberTypeSyntax.self) {
            let identity = member.baseType.trimmedDescription + "." + member.name.sourceIdentifierName
            if nominalNames[identity] != nil {
                return try named(type, resolving: resolving, lookup: identity, arguments: member.genericArgumentClause)
            }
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
        case "MemberID":
            // The key of one copy of a member: equality only, like a type parameter. Its values are model values.
            guard let model = Gate.memberIDArgument(in: type) else {
                throw CompiledValueType.diagnostic("types.MemberID", "MemberID takes the member's model type: MemberID<Device>")
            }
            let parameter = CompiledValueType.memberIDParameter(model: model.trimmedDescription)
            return .init(type: .parameter(parameter), view: .unsupported("member id"),
                         authored: .nominal("SwiftTLA.MemberID<\(model.trimmedDescription)>"))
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
        case "Function", "Dictionary", "FormalDictionary", "TotalMap", "FunctionExpr", "PartialFunction":
            let parts = try resolveArguments(expecting: 2)
            let view: FormalValueShape = name == "Function"
                ? .unsupported("total Function view")
                : .function(key: parts[0].view, value: parts[1].view)
            let authored: AuthoredSwiftType = switch name {
            case "Dictionary": .swiftDictionary(parts[0].authored, parts[1].authored)
            case "FormalDictionary": .formalDictionary(parts[0].authored, parts[1].authored)
            case "TotalMap": .totalMap(parts[0].authored, parts[1].authored)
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

    private func named(
        _ type: TypeSyntax, resolving: Set<String>, lookup: String? = nil, arguments: GenericArgumentClauseSyntax? = nil
    ) throws -> ResolvedSourceType {
        let source = type.trimmedDescription
        let identity = lookup ?? SwiftTLACheckedModel.Name.unescaped(source)
        let declarations = nominalNames[identity, default: []]
        guard declarations.count <= 1 else {
            throw CompiledValueType.diagnostic("types.\(identity)", "multiple declarations have the same Swift identifier")
        }
        guard let name = declarations.first else {
            throw CompiledValueType.diagnostic("types.\(identity)",
                "`\(source)` is not declared inside this model. Declare the structs and enums its state uses inside the "
                    + "model's struct. If `\(source)` is a model, mark the property that holds it @Owned or @Linked")
        }
        if let declaration = metadata.structs[name] {
            let identity = "struct:\(name)"
            guard !resolving.contains(identity) else {
                throw CompiledValueType.diagnostic("types.\(name)", "recursive Swift record requires a finite nonrecursive field shape")
            }
            let specialization = try recordSpecialization(
                declaration, arguments: arguments, resolving: resolving, name: name)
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
                        let concrete = specialization.substitutions?.rewrite(annotation).as(TypeSyntax.self) ?? annotation
                        value = try resolveType(concrete, resolving: resolving.union([identity]))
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
            let declarationName = Self.qualifiedName(of: declaration)
            let qualified = declarationName + specialization.suffix
            let type = CompiledValueType.nominalRecord(qualified, fields)
            authoredRecords[type] = .init(declarationName: declarationName,
                shortName: declaration.name.sourceIdentifierName, fields: authoredFields)
            return .init(type: type, view: .record(views), authored: .nominal(qualified))
        }
        guard arguments == nil else {
            throw CompiledValueType.diagnostic("types.\(name)", "declared nominal type does not accept generic arguments")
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

    private func recordSpecialization(
        _ declaration: StructDeclSyntax, arguments: GenericArgumentClauseSyntax?, resolving: Set<String>, name: String
    ) throws -> (suffix: String, substitutions: ConcreteRecordArguments?) {
        let parameters = declaration.genericParameterClause?.parameters.map { $0.name.sourceIdentifierName } ?? []
        let supplied = arguments?.arguments.map(\.argument) ?? []
        guard supplied.count == parameters.count else {
            let diagnostic = CompiledValueType.diagnostic("types.\(name)",
                "expected \(parameters.count) generic arguments, received \(supplied.count)")
            // A bare record spelling may have no use-site syntax. Its declaration is still source-backed.
            throw arguments == nil ? located(diagnostic, at: declaration.name) : diagnostic
        }
        guard !parameters.isEmpty else { return ("", nil) }
        let spellings = try supplied.map { argument in
            guard let syntax = argument.as(TypeSyntax.self) else {
                throw located(CompiledValueType.diagnostic("types.\(name)", "generic arguments must be types"), at: argument)
            }
            let resolved = try resolveType(syntax, resolving: resolving)
            guard let spelling = resolved.authored.concreteTypeSpelling else {
                throw located(CompiledValueType.diagnostic("types.\(name)",
                    "generic Swift records require concrete Swift type arguments"), at: argument)
            }
            // The argument was resolved in the caller's scope, including any nominal record it contains.
            // A field that substitutes this spelling must reuse that resolved type.
            types[spelling] = resolved
            return spelling
        }
        let substitutions = Dictionary(uniqueKeysWithValues: zip(parameters, spellings.map { TypeSyntax(stringLiteral: $0) }))
        return ("<" + spellings.joined(separator: ", ") + ">", ConcreteRecordArguments(substitutions))
    }

    private func located(_ diagnostic: CompilationDiagnostic, at source: some SyntaxProtocol) -> CompilationDiagnostic {
        var diagnostic = diagnostic
        diagnostic.sourceOffset = source.positionAfterSkippingLeadingTrivia.utf8Offset
        return diagnostic
    }
}

final class ConcreteRecordArguments: SyntaxRewriter {
    let substitutions: [String: TypeSyntax]

    let modelParameters: Set<String>

    init(_ substitutions: [String: TypeSyntax], modelParameters: Set<String> = []) {
        self.substitutions = substitutions
        self.modelParameters = modelParameters
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: MemberTypeSyntax) -> TypeSyntax {
        guard let parameter = node.baseType.as(IdentifierTypeSyntax.self),
              parameter.genericArgumentClause == nil, modelParameters.contains(parameter.name.sourceIdentifierName),
              node.genericArgumentClause == nil else { return super.visit(node) }
        switch node.name.sourceIdentifierName {
        case "Input", "Reply":
            return super.visit(node.with(\.name, .identifier("Step" + node.name.text)))
        default:
            return super.visit(node)
        }
    }

    override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
        if node.genericArgumentClause == nil, let type = substitutions[node.name.sourceIdentifierName] { return type }
        return super.visit(node)
    }
}

private extension AuthoredSwiftType {
    /// Canonical authored Swift spelling, including the representation of strings and collections.
    var concreteTypeSpelling: String? {
        switch self {
        case .int: return "Swift.Int"
        case .bool: return "Swift.Bool"
        case .swiftString: return "Swift.String"
        case .formalString: return "SwiftTLA._NativeString"
        case .nominal(let name): return name
        case .parameter, .builder: return nil
        case .optional(let element): return element.concreteTypeSpelling.map { $0 + "?" }
        case .array(let element): return genericType("Swift.Array", [element])
        case .swiftSet(let element): return genericType("Swift.Set", [element])
        case .formalSet(let element): return genericType("SwiftTLA._NativeSet", [element])
        case .swiftDictionary(let key, let value): return genericType("Swift.Dictionary", [key, value])
        case .formalDictionary(let key, let value): return genericType("SwiftTLA._NativeDictionary", [key, value])
        case .totalMap(let key, let value): return genericType("SwiftTLA.TotalMap", [key, value])
        case .zeroBasedSequence(let element): return genericType("SwiftTLA.ZeroBasedSequence", [element])
        case .oneOf(let first, let second): return genericType("SwiftTLA.OneOf", [first, second])
        case .tuple(let elements):
            let names = ["Pair", "Triple", "Quadruple", "Quintuple"]
            guard (2...5).contains(elements.count) else { return nil }
            return genericType("SwiftTLA." + names[elements.count - 2], elements)
        }
    }

    private func genericType(_ name: String, _ arguments: [AuthoredSwiftType]) -> String? {
        let spellings = arguments.compactMap(\.concreteTypeSpelling)
        guard spellings.count == arguments.count else { return nil }
        return name + "<" + spellings.joined(separator: ", ") + ">"
    }
}

extension SourceTypeResolver {
    package func resolve(in compilation: LoweredModule) throws -> CompiledTypeInputs {
        let namedDomains = self.namedDomains
        let formalNames = Dictionary(uniqueKeysWithValues: namedDomains.keys.map {
            ($0, SwiftTLACheckedModel.Name.unescaped($0))
        })
        return try CompiledTypeInputs(compilation: compilation,
            types: CompiledTypeContext(enums: enums, formalNames: formalNames),
            resolveSourceType: resolve)
    }
}

/// One source type owns both its execution representation and checked-view contract.
private struct ResolvedSourceType {
    let type: CompiledValueType
    let view: FormalValueShape
    /// The author's Swift spelling, with typealiases expanded.
    let authored: AuthoredSwiftType
}
