import SwiftParser
import SwiftSyntax
import SwiftTLA

package enum SourceDeclarationTypes {
    /// Whether `clause` throws the library's refusal: plain `throws`, or `throws(Refusal)`.
    package static func throwsRefusal(_ clause: ThrowsClauseSyntax) -> Bool {
        guard let type = clause.type?.trimmedDescription else { return true }
        return type == "Refusal" || type == "SwiftTLA.Refusal"
    }

    /// Swift has no raw-value enum cases with associated values. Use their base names for control labels.
    package static func actionLabelCases(in action: EnumDeclSyntax) -> [TokenSyntax] {
        let members = action.memberBlock.members
        guard !members.contains(where: {
            $0.decl.as(StructDeclSyntax.self)?.name.text == "Label"
                || $0.decl.as(EnumDeclSyntax.self)?.name.text == "Label"
                || $0.decl.as(TypeAliasDeclSyntax.self)?.name.text == "Label"
        }) else { return [] }
        let cases = members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap(\.elements)
        guard cases.contains(where: { $0.parameterClause != nil }) else { return [] }
        var seen = Set<String>()
        return cases.map(\.name).filter { seen.insert($0.sourceIdentifierName).inserted }
    }

    package static func actionLabels(in action: EnumDeclSyntax) throws -> SourceEnum? {
        let cases = actionLabelCases(in: action)
        guard !cases.isEmpty else { return nil }
        var names: [String: String] = [:]
        for member in action.memberBlock.members {
            guard let declaration = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
            let attributes = actionNameAttributes(in: declaration)
            guard !attributes.isEmpty else { continue }
            guard attributes.count == 1, declaration.elements.count == 1, let element = declaration.elements.first,
                  let args = attributes[0].arguments?.as(LabeledExprListSyntax.self), args.count == 1,
                  let raw = args.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  !raw.isEmpty, names.updateValue(raw, forKey: element.name.sourceIdentifierName) == nil else {
                throw SourceParseDiagnostic(message: "Give one action case one literal TLA name.", source: declaration.trimmedDescription)
            }
        }
        let entries = cases.map { token -> (name: String, value: TLAValue) in
            let name = token.sourceIdentifierName
            return (name, .string(names[name] ?? name))
        }
        guard Set(entries.map(\.value)).count == entries.count else {
            throw SourceParseDiagnostic(message: "Use a different TLA label for each action.", source: action.name.text)
        }
        return SourceEnum(typeName: action.name.text + ".Label", cases: entries)
    }

    package static func actionNameAttributes(in declaration: EnumCaseDeclSyntax) -> [AttributeSyntax] {
        declaration.attributes.compactMap { $0.as(AttributeSyntax.self) }.filter { attribute in
            if let name = attribute.attributeName.as(IdentifierTypeSyntax.self) {
                return name.name.sourceIdentifierName == "TLAName"
            }
            guard let name = attribute.attributeName.as(MemberTypeSyntax.self),
                  let module = name.baseType.as(IdentifierTypeSyntax.self) else { return false }
            return module.name.sourceIdentifierName == "SwiftTLAMacros" && name.name.sourceIdentifierName == "TLAName"
        }
    }

    package static func declaresMember(named name: String, in members: MemberBlockItemListSyntax) -> Bool {
        members.contains { member in
            if member.decl.asProtocol(NamedDeclSyntax.self)?.name.sourceIdentifierName == name { return true }
            if let binding = member.decl.as(VariableDeclSyntax.self) {
                return binding.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName == name }
            }
            return member.decl.as(EnumCaseDeclSyntax.self)?.elements.contains { $0.name.sourceIdentifierName == name } == true
        }
    }

    package static func metadata(
        in members: MemberBlockItemListSyntax,
        enums: [SourceEnum]? = nil, actionNamespace: String? = nil, typeParameters: [String] = [],
        linked: [DeclSyntax] = [], structOwner: String? = nil
    ) throws -> SourceTypeMetadata {
        var enums = try enums ?? collectEnumVariables(from: members)
        var typeNames = Set<String>()
        for member in members {
            let name: TokenSyntax?
            if let declaration = member.decl.as(TypeAliasDeclSyntax.self) { name = declaration.name }
            else if let declaration = member.decl.as(StructDeclSyntax.self) { name = declaration.name }
            else if let declaration = member.decl.as(EnumDeclSyntax.self) { name = declaration.name }
            else { name = nil }
            if let name, !typeNames.insert(name.sourceIdentifierName).inserted || typeParameters.contains(name.sourceIdentifierName) {
                throw ModelMacroError.duplicateTypeDeclaration(typeName: name.sourceIdentifierName)
            }
        }
        let aliases = Dictionary(uniqueKeysWithValues: members.compactMap { member -> (String, TypeSyntax)? in
            guard let alias = member.decl.as(TypeAliasDeclSyntax.self) else { return nil }
            return (alias.name.sourceIdentifierName, alias.initializer.value)
        })
        var structs = Dictionary(uniqueKeysWithValues: members.compactMap { member in
            member.decl.as(StructDeclSyntax.self).map { ($0.name.text, $0) }
        })
        let structQualifications = structOwner.map { owner in
            Dictionary(uniqueKeysWithValues: structs.map { name, declaration in
                (owner + "." + declaration.name.sourceIdentifierName, name)
            })
        } ?? [:]
        // A shared declaration from a linked module is a top-level type. The model's own type of the same name
        // shadows it, as in Swift.
        let shared = linked.filter { declaration in
            guard let name = declaration.asProtocol(NamedDeclSyntax.self)?.name.sourceIdentifierName else { return false }
            return !typeNames.contains(name) && !typeParameters.contains(name)
        }
        for declaration in shared {
            if let record = declaration.as(StructDeclSyntax.self) { structs[record.name.text] = record }
        }
        enums += try collectEnumVariables(from: MemberBlockItemListSyntax(shared.map { MemberBlockItemSyntax(decl: $0) }))
        var allEnums = enums
        if let actionNamespace, let action = members.compactMap({ $0.decl.as(EnumDeclSyntax.self) })
            .first(where: { $0.name.text == actionNamespace }) {
            for member in action.memberBlock.members {
                if let record = member.decl.as(StructDeclSyntax.self) {
                    structs[actionNamespace + "." + record.name.text] = record
                }
            }
            if let labels = try actionLabels(in: action) { allEnums.append(labels) }
            allEnums += try collectEnumVariables(from: action.memberBlock.members, prefix: actionNamespace + ".")
        }
        let variants = collectVariantEnums(from: members, excluding: actionNamespace).merging(
            collectVariantEnums(from: MemberBlockItemListSyntax(shared.map { MemberBlockItemSyntax(decl: $0) }), excluding: nil)
        ) { own, _ in own }
        return SourceTypeMetadata(aliases: aliases, structs: structs, enums: allEnums, actionNamespace: actionNamespace,
            typeParameters: typeParameters, variants: variants, structQualifications: structQualifications)
    }

    /// Qualified spellings must name the module that owns the recognized type.
    package static func inheritedTypeNames(in clause: InheritanceClauseSyntax?) -> Set<String> {
        Set(clause?.inheritedTypes.compactMap { inherited -> String? in
            // Generated code names the standard types through the library, so a model's own `Swift` or `String` cannot hide them.
            switch inherited.type.trimmedDescription {
            case "SwiftTLA.TLAValue.StringLiteralType": return "String"
            case "SwiftTLA.TLAValue.IntegerLiteralType": return "Int"
            default: break
            }
            if let type = inherited.type.as(IdentifierTypeSyntax.self), type.genericArgumentClause == nil {
                return type.name.sourceIdentifierName
            }
            guard let type = inherited.type.as(MemberTypeSyntax.self), type.genericArgumentClause == nil,
                  let module = type.baseType.as(IdentifierTypeSyntax.self), module.genericArgumentClause == nil
            else { return nil }
            let name = type.name.sourceIdentifierName
            switch (module.name.sourceIdentifierName, name) {
            case ("Swift", "Int"), ("Swift", "String"), ("Swift", "CaseIterable"),
                 ("SwiftTLA", "TLAValueType"), ("SwiftTLA", "FiniteTLAValueDomain"), ("SwiftTLA", "NoneEncodedOptionalElement"):
                return name
            default: return nil
            }
        } ?? [])
    }

    /// The protocols an enum declares, with `CaseIterable` added for a plain enum: no raw type, no payloads, no generic
    /// parameters, no mark such as `@Outputs`, and not an `Error`. Swift derives `CaseIterable` for such an enum, so a model need not
    /// say it: its cases are model values either way.
    package static func inheritedTypeNames(of declaration: EnumDeclSyntax) -> Set<String> {
        var names = inheritedTypeNames(in: declaration.inheritanceClause)
        let written = Set(declaration.inheritanceClause?.inheritedTypes.map { $0.type.trimmedDescription } ?? [])
        let cases = declaration.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap(\.elements)
        let marked = declaration.attributes.contains { attribute in
            guard let name = attribute.as(AttributeSyntax.self).flatMap(attributeName) else { return true }
            return !name.hasPrefix("_TLA") && name != "TLAShared"
        }
        if declaration.genericParameterClause == nil, !marked, !cases.isEmpty,
           cases.allSatisfy({ $0.parameterClause == nil && $0.rawValue == nil }),
           names.isDisjoint(with: ["Int", "String", "TLAValueType", "FiniteTLAValueDomain", "NoneEncodedOptionalElement"]),
           !written.contains("Error"), !written.contains("Swift.Error") {
            names.insert("CaseIterable")
        }
        return names
    }

    package static func infersFiniteEnumConformance(_ inheritedNames: Set<String>) -> Bool {
        (inheritedNames.contains("CaseIterable") || inheritedNames.contains("NoneEncodedOptionalElement"))
            && !inheritedNames.contains("TLAValueType")
            && !inheritedNames.contains("FiniteTLAValueDomain")
    }

    /// A finite enum without a raw type: its cases are TLC model values named by the case or its `@TLAName`.
    package static func isModelValueEnum(_ inheritedNames: Set<String>) -> Bool {
        inheritedNames.contains("CaseIterable") && !inheritedNames.contains("Int") && !inheritedNames.contains("String")
            && !inheritedNames.contains("TLAValueType") && !inheritedNames.contains("FiniteTLAValueDomain")
    }

    /// The formal name of a model-value case: its `@TLAName` literal, or the case name.
    package static func modelValueName(of element: EnumCaseElementSyntax, in declaration: EnumCaseDeclSyntax) -> String {
        let renamed = actionNameAttributes(in: declaration).first.flatMap { attribute in
            attribute.arguments?.as(LabeledExprListSyntax.self)?.first?.expression
                .as(StringLiteralExprSyntax.self)?.representedLiteralValue
        }
        return declaration.elements.count == 1 ? renamed ?? element.name.sourceIdentifierName : element.name.sourceIdentifierName
    }

    package static func collectEnumVariables(from members: MemberBlockItemListSyntax, prefix: String = "") throws -> [SourceEnum] {
        var enums: [SourceEnum] = []
        for member in members {
            guard let enumDecl = member.decl.as(EnumDeclSyntax.self) else { continue }

            let inheritedNames = inheritedTypeNames(of: enumDecl)
            let intBacked = inheritedNames.contains("Int")
            let stringBacked = inheritedNames.contains("String")
            let modelValued = isModelValueEnum(inheritedNames)
            guard intBacked || stringBacked || modelValued else { continue }
            let formalValue = inheritedNames.contains("TLAValueType")
                || inheritedNames.contains("FiniteTLAValueDomain")
            let supportsOptional = inheritedNames.contains("NoneEncodedOptionalElement")
            let inferredFiniteDomain = infersFiniteEnumConformance(inheritedNames)
            guard formalValue || inferredFiniteDomain || supportsOptional else {
                continue
            }

            if modelValued, declaresMember(named: "tlaValue", in: enumDecl.memberBlock.members) {
                throw ModelMacroError.unsupportedEnumEncoding(typeName: enumDecl.name.text)
            }
            let encoding: EnumEncoding = modelValued ? .rawValue("constant") : try enumEncoding(in: enumDecl, intBacked: intBacked)
            var cases: [(name: String, value: TLAValue)] = []
            var caseNames = Set<String>()
            var caseValues = Set<TLAValue>()
            var nextInteger: Int? = 0
            for caseMember in enumDecl.memberBlock.members {
                guard let caseDecl = caseMember.decl.as(EnumCaseDeclSyntax.self) else { continue }
                for element in caseDecl.elements {
                    let value: TLAValue
                    if let rawValue = element.rawValue?.value {
                        if intBacked,
                           let val = SourceIntegerLiteral.value(rawValue) {
                            value = .int(val)
                            let next = val.addingReportingOverflow(1)
                            nextInteger = next.overflow ? nil : next.partialValue
                        } else if stringBacked,
                                  let raw = rawValue.as(StringLiteralExprSyntax.self),
                                  let val = raw.representedLiteralValue {
                            value = .string(val)
                        } else {
                            throw ModelMacroError.invalidEnumRawValue(
                                typeName: enumDecl.name.sourceIdentifierName,
                                caseName: element.name.sourceIdentifierName)
                        }
                    } else if intBacked {
                        guard let integer = nextInteger else {
                            throw ModelMacroError.invalidEnumRawValue(
                                typeName: enumDecl.name.sourceIdentifierName,
                                caseName: element.name.sourceIdentifierName)
                        }
                        value = .int(integer)
                        let next = integer.addingReportingOverflow(1)
                        nextInteger = next.overflow ? nil : next.partialValue
                    } else if modelValued {
                        value = .string(modelValueName(of: element, in: caseDecl))
                    } else {
                        value = .string(element.name.sourceIdentifierName)
                    }
                    let caseName = element.name.sourceIdentifierName
                    let caseEncoding: EnumCaseEncoding
                    switch encoding {
                    case .rawValue(let name): caseEncoding = .rawValue(name)
                    case .cases(let encodings):
                        guard let encoding = encodings[caseName] else {
                            throw ModelMacroError.unsupportedEnumEncoding(typeName: enumDecl.name.text)
                        }
                        caseEncoding = encoding
                    }
                    let encoded: TLAValue
                    switch caseEncoding {
                    case .literal(let literal): encoded = literal
                    case .rawValue("constant"):
                        if case .string(let raw) = value { encoded = .constant(raw) } else { encoded = value }
                    case .rawValue("canonicalSwiftString"):
                        if case .string(let raw) = value { encoded = .canonicalSwiftString(raw) } else { encoded = value }
                    case .rawValue: encoded = value
                    }
                    guard caseNames.insert(caseName).inserted else {
                        throw ModelMacroError.duplicateEnumCase(typeName: enumDecl.name.sourceIdentifierName, caseName: caseName)
                    }
                    // Normalization must not reject distinct raw declarations.
                    let uniquenessValue: TLAValue
                    if case .rawValue("canonicalSwiftString") = caseEncoding { uniquenessValue = value } else { uniquenessValue = encoded }
                    guard caseValues.insert(uniquenessValue).inserted else {
                        throw ModelMacroError.duplicateEnumRawValue(typeName: enumDecl.name.sourceIdentifierName, caseName: caseName)
                    }
                    cases.append((caseName, encoded))
                }
            }

            if case .cases(let encodings) = encoding, Set(encodings.keys) != caseNames {
                throw ModelMacroError.unsupportedEnumEncoding(typeName: enumDecl.name.text)
            }
            if supportsOptional, cases.contains(where: { $0.value == .string("none") }) {
                throw CompiledValueType.diagnostic("types." + enumDecl.name.text,
                    "the formal string \"none\" is reserved for nil")
            }
            var sourceEnum = SourceEnum(
                typeName: prefix + enumDecl.name.text,
                cases: cases,
                finiteValues: try finiteValues(in: enumDecl, cases: cases),
                isFiniteDomain: inheritedNames.contains("FiniteTLAValueDomain") || inferredFiniteDomain || supportsOptional,
                supportsOptional: supportsOptional
            )
            sourceEnum.ownsSetIdentity = inheritedNames.contains("FormalCollectionElement") || inferredFiniteDomain
            enums.append(sourceEnum)
        }
        return enums
    }

    private enum EnumCaseEncoding {
        case rawValue(String)
        case literal(TLAValue)
    }

    private enum EnumEncoding {
        case rawValue(String)
        case cases([String: EnumCaseEncoding])
    }

    private static func enumEncoding(in declaration: EnumDeclSyntax, intBacked: Bool) throws -> EnumEncoding {
        let encodings = declaration.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.filter {
            $0.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "tlaValue" }
        }
        guard let encoding = encodings.first else { return .rawValue(intBacked ? "int" : "canonicalSwiftString") }
        let failure = ModelMacroError.unsupportedEnumEncoding(typeName: declaration.name.text)
        guard encodings.count == 1, encoding.bindings.count == 1,
              !encoding.modifiers.contains(where: { $0.name.text == "static" }),
              let binding = encoding.bindings.first, binding.initializer == nil,
              let accessors = binding.accessorBlock?.accessors else { throw failure }
        let statements: CodeBlockItemListSyntax
        if let body = accessors.as(CodeBlockItemListSyntax.self) {
            statements = body
        } else if let getters = accessors.as(AccessorDeclListSyntax.self), getters.count == 1,
                  let getter = getters.first, getter.accessorSpecifier.tokenKind == .keyword(.get),
                  getter.effectSpecifiers == nil, let body = getter.body {
            statements = body.statements
        } else { throw failure }
        func expression(in statements: CodeBlockItemListSyntax) -> ExprSyntax? {
            guard statements.count == 1, let statement = statements.first else { return nil }
            if case .expr(let value) = statement.item { return value }
            if let statement = statement.item.as(ExpressionStmtSyntax.self) { return statement.expression }
            return statement.item.as(ReturnStmtSyntax.self)?.expression
        }
        guard let body = expression(in: statements) else { throw failure }
        if let choice = body.as(SwitchExprSyntax.self) {
            guard choice.subject.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { throw failure }
            var names: [String: EnumCaseEncoding] = [:]
            for branch in choice.cases {
                guard let branch = branch.as(SwitchCaseSyntax.self),
                      let label = branch.label.as(SwitchCaseLabelSyntax.self),
                      let result = expression(in: branch.statements) else { throw failure }
                let constructor = try caseEncoding(result, intBacked: intBacked, failure: failure)
                for item in label.caseItems {
                    guard item.whereClause == nil,
                          let pattern = item.pattern.as(ExpressionPatternSyntax.self),
                          let member = pattern.expression.as(MemberAccessExprSyntax.self),
                          member.base == nil,
                          names.updateValue(constructor, forKey: member.declName.baseName.sourceIdentifierName) == nil
                    else { throw failure }
                }
            }
            return .cases(names)
        }
        guard case .rawValue(let constructor) = try caseEncoding(body, intBacked: intBacked, failure: failure) else { throw failure }
        return .rawValue(constructor)
    }

    private static func caseEncoding(
        _ expression: ExprSyntax, intBacked: Bool, failure: ModelMacroError
    ) throws -> EnumCaseEncoding {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.arguments.count == 1, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let constructor = call.calledExpression.as(MemberAccessExprSyntax.self),
              constructor.base == nil || constructor.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "TLAValue",
              let argument = call.arguments.first, argument.label == nil else { throw failure }
        let isRawValue = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "rawValue"
            || argument.expression.as(MemberAccessExprSyntax.self).map {
                $0.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self"
                    && $0.declName.baseName.text == "rawValue"
            } == true
        let name = constructor.declName.baseName.text
        guard (intBacked ? ["int"] : ["string", "constant"]).contains(name) else { throw failure }
        if isRawValue { return .rawValue(name) }
        if intBacked, let value = SourceIntegerLiteral.value(argument.expression) { return .literal(.int(value)) }
        if !intBacked, let literal = argument.expression.as(StringLiteralExprSyntax.self),
           let value = literal.representedLiteralValue {
            return .literal(name == "constant" ? .constant(value) : .string(value))
        }
        throw failure
    }

    private static func finiteValues(
        in enumDecl: EnumDeclSyntax,
        cases: [(name: String, value: TLAValue)]
    ) throws -> [TLAValue] {
        let declarations = enumDecl.memberBlock.members.compactMap {
            $0.decl.as(VariableDeclSyntax.self)
        }
        let bindings = declarations.filter {
            $0.modifiers.contains(where: { $0.name.text == "static" })
        }.flatMap { Array($0.bindings) }
        let domains = bindings.filter {
            $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "finiteValues"
        }
        guard let binding = domains.first else { return cases.map(\.value) }
        let failure = ModelMacroError.dynamicFiniteDomain(typeName: enumDecl.name.text)
        guard domains.count == 1,
              declarations.contains(where: {
                  $0.bindingSpecifier.tokenKind == .keyword(.let) && $0.bindings.contains(binding)
              }),
              binding.accessorBlock == nil,
              let initializer = binding.initializer?.value else { throw failure }

        func localName(_ expression: ExprSyntax) -> String? {
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                return reference.baseName.sourceIdentifierName
            }
            guard let member = expression.as(MemberAccessExprSyntax.self) else { return nil }
            if let base = member.base {
                guard let reference = base.as(DeclReferenceExprSyntax.self),
                      ["Self", enumDecl.name.text].contains(reference.baseName.text) else { return nil }
            }
            return member.declName.baseName.sourceIdentifierName
        }

        if localName(initializer) == "allCases" {
            guard !bindings.contains(where: {
                $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "allCases"
            }) else { throw failure }
            return cases.map(\.value)
        }
        guard let array = initializer.as(ArrayExprSyntax.self) else { throw failure }
        return try array.elements.map { element in
            guard let name = localName(element.expression),
                  let value = cases.first(where: { $0.name == name })?.value else { throw failure }
            return value
        }
    }

}

package enum ModelMacroError: Error, CustomStringConvertible, Equatable {
    case invalidHost
    case emptyState
    case dynamicFiniteDomain(typeName: String)
    case invalidEnumRawValue(typeName: String, caseName: String)
    case duplicateTypeDeclaration(typeName: String)
    case duplicateEnumCase(typeName: String, caseName: String)
    case duplicateEnumRawValue(typeName: String, caseName: String)
    case unsupportedEnumEncoding(typeName: String)
    case emptyFiniteEnum
    case emptyValueEnum
    case invalidSharedDeclaration

    package var description: String {
        switch self {
        case .invalidHost: "A model declaration must be a struct."
        case .emptyState: "Declare a state property or an @Action, or use @Assumption for an assumption-only model."
        case .dynamicFiniteDomain(let typeName): "Enum \(typeName).finiteValues must be an array of its declared cases or synthesized allCases; dynamic or computed domains are not supported"
        case .unsupportedEnumEncoding(let typeName):
            "Enum \(typeName).tlaValue must encode rawValue as .string, .constant, or .int matching its raw type, "
            + "or encode each case as a literal through an exhaustive switch self; dynamic encodings are not supported"
        case .duplicateTypeDeclaration(let typeName): "Type '\(typeName)' is declared more than once in the model"
        case .duplicateEnumCase(let typeName, let caseName): "Enum \(typeName) declares case '\(caseName)' more than once"
        case .duplicateEnumRawValue(let typeName, let caseName): "Enum \(typeName) case '\(caseName)' repeats an earlier case's raw value"
        case .invalidEnumRawValue(let typeName, let caseName):
            "Enum \(typeName) case '\(caseName)' requires an integer or string literal raw value"
        case .emptyFiniteEnum: "A SwiftTLA finite enum must declare at least one case"
        case .emptyValueEnum: "A SwiftTLA value enum must declare at least one case"
        case .invalidSharedDeclaration: "@TLAShared requires a struct or an enum"
        }
    }
}
