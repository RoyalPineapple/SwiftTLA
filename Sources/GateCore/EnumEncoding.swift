import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel

extension EnumReader {
    func tagField(_ declaration: EnumDeclSyntax) throws(Refusal) -> String {
        guard let mark = declaration.attributes.attribute("TLATag") else { return "tag" }
        let marks = declaration.attributes.compactMap { $0.as(AttributeSyntax.self) }.filter {
            $0.attributeName.trimmedDescription.split(separator: ".").last == "TLATag"
        }
        guard marks.count == 1, let arguments = mark.argumentList, arguments.count == 1, let first = arguments.first,
              first.label == nil, let field = first.expression.as(StringLiteralExprSyntax.self)?.modelStringValue,
              Self.identifier(field) else { throw expressions.refuse(mark, "Give the tag one field name, as in `@TLATag(\"type\")`.") }
        return field
    }

    private struct Encoding: Hashable {
        let modelValue: Bool
        let literal: String?
    }

    /// The finite enum contract admits only a fixed mapping from cases to formal values.
    /// No user code runs while reading the declaration.
    func encode(
        _ declaration: EnumDeclSyntax, _ cases: [ModelType.Enumeration.Case], finite: Bool, raw: Bool, aliases: Bool = false
    ) throws(Refusal) -> [ModelType.Enumeration.Case] {
        let names = Set(cases.map(\.name))
        var seen: Set<String> = []
        var mapping: [String: Encoding] = [:]
        var inverse: InitializerDeclSyntax?
        for member in declaration.memberBlock.members where !member.decl.is(EnumCaseDeclSyntax.self) {
            // A computed property or method reads as a helper that takes the value (ModelReader declares it).
            if finite, Self.isHelper(member.decl) { continue }
            let refusal = expressions.refuse(member.decl, "An enum holds only its cases in the subset.")
            guard finite else { throw refusal }
            if let initializer = member.decl.as(InitializerDeclSyntax.self), raw, inverse == nil {
                inverse = initializer
                continue
            }
            guard let property = member.decl.as(VariableDeclSyntax.self), property.attributes.isEmpty,
                property.bindings.count == 1, let binding = property.bindings.first,
                let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                seen.insert(name).inserted else { throw refusal }
            let isStatic = property.modifiers.contains { $0.name.tokenKind == .keyword(.static) }
            let body = binding.accessorBlock?.accessors.as(CodeBlockItemListSyntax.self)
            switch name {
            case "defaultValue" where isStatic:
                let initial = binding.initializer?.value ?? body.flatMap(Self.only)
                guard binding.accessorBlock == nil || body != nil, let chosen = initial?.as(MemberAccessExprSyntax.self),
                    chosen.base == nil || ["Self", declaration.name.text].contains(chosen.base?.trimmedDescription ?? ""),
                    names.contains(chosen.declName.baseName.text) else {
                    throw expressions.refuse(binding, "A finite enum's default value must be one of its cases.")
                }
            case "finiteValues" where isStatic:
                guard binding.accessorBlock == nil, property.bindingSpecifier.tokenKind == .keyword(.let),
                    let value = binding.initializer?.value else { throw refusal }
                if !aliases, value.as(DeclReferenceExprSyntax.self)?.baseName.text == "allCases",
                    declaration.inheritanceClause?.inheritedTypes.contains(where: { $0.type.trimmedDescription == "CaseIterable" }) == true {
                    continue
                }
                // A finite domain need not be CaseIterable. Preserve declared order and require
                // an exact enumeration, so that the reader never silently widens a Swift domain.
                let listed = value.as(ArrayExprSyntax.self)?.elements.map { item -> String? in
                    guard let access = item.expression.as(MemberAccessExprSyntax.self),
                        access.base == nil || ["Self", declaration.name.text].contains(access.base?.trimmedDescription ?? "")
                    else { return nil }
                    return access.declName.baseName.text
                }
                guard listed == cases.map({ Optional($0.name) }) else {
                    throw expressions.refuse(binding, .checked(.finiteValuesList, "List every case once in declaration order or use `allCases`."))
                }
            case "tlaValue" where raw && !isStatic:
                guard binding.typeAnnotation?.type.trimmedDescription == "TLAValue", let body, let result = Self.only(body) else { throw refusal }
                mapping = try encodings(result, names: names)
            default: throw refusal
            }
        }
        if aliases, !seen.contains("finiteValues") || !mapping.isEmpty || inverse != nil {
            throw expressions.refuse(declaration.name, "List one representative of every raw string in `finiteValues` and use the standard encoding.")
        }
        guard finite else { return cases }
        if case .integer = cases.first?.encoding { return cases }
        if let inverse, !Self.isInverse(inverse, mapping: mapping) {
            throw expressions.refuse(inverse, "A formal initializer must invert the declared enum encoding.")
        }
        var values: Set<Encoding> = []
        var encoded: [ModelType.Enumeration.Case] = []
        for item in cases {
            let encoding = mapping[item.name]
            let text = encoding?.literal ?? item.rawValue ?? item.text
            let modelValue = encoding?.modelValue ?? !raw
            guard values.insert(.init(modelValue: modelValue, literal: text)).inserted else {
                throw expressions.refuse(declaration.name, "Each enum case must have a distinct formal value.")
            }
            if modelValue && !Self.identifier(text) {
                throw expressions.refuse(declaration.name, "A model value must have a TLA+ identifier as its name.")
            }
            encoded.append(.init(name: item.name, text: text, isModelValue: modelValue, rawValue: item.rawValue))
        }
        return encoded
    }

    /// An instance `var name: Type { ... }` or a non-mutating `func name(...) -> Type { ... }` with no marks.
    static func isHelper(_ decl: DeclSyntax) -> Bool {
        if let variable = decl.as(VariableDeclSyntax.self) {
            guard variable.attributes.isEmpty, !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
                  variable.bindings.count == 1, let binding = variable.bindings.first, binding.typeAnnotation != nil,
                  case .getter? = binding.accessorBlock?.accessors,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  !["tlaValue", "rawValue", "description"].contains(name) else { return false }
            return true
        }
        if let function = decl.as(FunctionDeclSyntax.self) {
            return function.attributes.isEmpty && function.body != nil && function.signature.returnClause != nil
                && function.signature.effectSpecifiers == nil && function.genericParameterClause == nil
                && !function.modifiers.contains(where: { [.keyword(.static), .keyword(.mutating)].contains($0.name.tokenKind) })
        }
        return false
    }

    private static func identifier(_ text: String) -> Bool {
        text.utf8.contains { (65...90).contains($0) || (97...122).contains($0) }
            && text.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
    }

    private static func only(_ body: CodeBlockItemListSyntax) -> ExprSyntax? {
        guard body.count == 1, let first = body.first else { return nil }
        return first.item.as(ExprSyntax.self) ?? first.item.as(ExpressionStmtSyntax.self)?.expression
            ?? first.item.as(ReturnStmtSyntax.self)?.expression
    }

    private func encodings(_ body: ExprSyntax, names: Set<String>) throws(Refusal) -> [String: Encoding] {
        let failure = expressions.refuse(body, "Encode each case once as `.constant` or `.string` of its raw value or a literal.")
        guard let choice = body.as(SwitchExprSyntax.self) else {
            guard let one = Self.encoding(body), one.literal == nil else { throw failure }
            return Dictionary(uniqueKeysWithValues: names.map { ($0, one) })
        }
        guard choice.subject.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { throw failure }
        var result: [String: Encoding] = [:]
        for branch in choice.cases {
            guard let branch = branch.as(SwitchCaseSyntax.self), let label = branch.label.as(SwitchCaseLabelSyntax.self),
                let value = Self.only(branch.statements), let encoding = Self.encoding(value) else { throw failure }
            for pattern in label.caseItems {
                guard pattern.whereClause == nil, let expression = pattern.pattern.as(ExpressionPatternSyntax.self),
                    let item = expression.expression.as(MemberAccessExprSyntax.self), item.base == nil,
                    result.updateValue(encoding, forKey: item.declName.baseName.text) == nil else { throw failure }
            }
        }
        guard Set(result.keys) == names else { throw failure }
        return result
    }

    private static func encoding(_ value: ExprSyntax) -> Encoding? {
        guard let call = value.as(FunctionCallExprSyntax.self), call.arguments.count == 1, call.trailingClosure == nil,
            call.additionalTrailingClosures.isEmpty, let argument = call.arguments.first, argument.label == nil,
            let constructor = call.calledExpression.as(MemberAccessExprSyntax.self),
            constructor.base == nil || constructor.base?.trimmedDescription == "TLAValue",
            ["constant", "string"].contains(constructor.declName.baseName.text) else { return nil }
        let modelValue = constructor.declName.baseName.text == "constant"
        if ["rawValue", "self.rawValue"].contains(argument.expression.trimmedDescription) {
            return Encoding(modelValue: modelValue, literal: nil)
        }
        guard let text = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
            text.unicodeScalars.allSatisfy(\.isASCII) else { return nil }
        return Encoding(modelValue: modelValue, literal: text)
    }

    // The inverse either looks up the formal value in all cases, or decodes the single
    // raw-value constructor used by every case. Both must fail on an unknown value.
    private static func isInverse(_ initializer: InitializerDeclSyntax, mapping: [String: Encoding]) -> Bool {
        let parameters = initializer.signature.parameterClause.parameters
        guard initializer.optionalMark?.text == "?", initializer.signature.effectSpecifiers == nil,
            initializer.genericParameterClause == nil, initializer.attributes.isEmpty, parameters.count == 1,
            let parameter = parameters.first, parameter.firstName.text == "formalValue", parameter.type.trimmedDescription == "TLAValue",
            let statements = initializer.body?.statements, statements.count == 2,
            let check = statements.first?.item.as(GuardStmtSyntax.self), check.conditions.count == 1,
            let condition = check.conditions.first, Self.only(check.body.statements)?.is(NilLiteralExprSyntax.self) == true,
            let finish = statements.last?.item.as(ExprSyntax.self) else { return false }
        let argument = parameter.secondName?.text ?? parameter.firstName.text
        if let binding = condition.condition.as(OptionalBindingConditionSyntax.self),
            let bound = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
            let lookup = binding.initializer?.value {
            let tokens = ["Self", ".", "allCases", ".", "first", "(", "where", ":", "{", "$0", ".", "tlaValue", "==", argument, "}", ")"]
            return lookup.tokens(viewMode: .sourceAccurate).map(\.text) == tokens
                && finish.tokens(viewMode: .sourceAccurate).map(\.text) == ["self", "=", bound]
        }
        guard let match = condition.condition.as(MatchingPatternConditionSyntax.self),
            match.initializer.value.as(DeclReferenceExprSyntax.self)?.baseName.text == argument,
            let first = mapping.values.first, first.literal == nil, mapping.values.allSatisfy({ $0 == first }) else { return false }
        let pattern = match.pattern.tokens(viewMode: .sourceAccurate).map(\.text)
        guard pattern.count == 6, pattern == [".", first.modelValue ? "constant" : "string", "(", "let", pattern[4], ")"] else { return false }
        return finish.tokens(viewMode: .sourceAccurate).map(\.text) == ["self", ".", "init", "(", "rawValue", ":", pattern[4], ")"]
    }
}

extension EnumReader {
    /// Explicit raw values reset the Swift sequence. The first implicit value is zero.
    func integerEnum(_ declaration: EnumDeclSyntax, inherited: [String]) throws(Refusal) -> Declared {
        let refusal = expressions.refuse(declaration.name, "An integer enum is `Int, CaseIterable` with decimal case values.")
        guard inherited.contains("CaseIterable"), !inherited.contains("String"), !declaration.attributes.has(Vocabulary.outputs) else {
            throw refusal
        }
        var next = 0
        var seen: Set<Int> = []
        var cases: [ModelType.Enumeration.Case] = []
        for member in declaration.memberBlock.members {
            if member.decl.is(VariableDeclSyntax.self), inherited.contains("FiniteTLAValueDomain") { continue }
            guard let list = member.decl.as(EnumCaseDeclSyntax.self), list.attributes.isEmpty else { throw refusal }
            for item in list.elements {
                guard item.parameterClause == nil else { throw refusal }
                if let written = item.rawValue?.value {
                    let negative = written.as(PrefixOperatorExprSyntax.self)
                    guard negative == nil || negative?.operator.text == "-",
                        let literal = (negative?.expression ?? written).as(IntegerLiteralExprSyntax.self),
                        let number = Int(literal.literal.text.filter { $0 != "_" }) else { throw refusal }
                    next = negative == nil ? number : -number
                }
                guard (-Int(Int32.max)...Int(Int32.max)).contains(next), seen.insert(next).inserted else {
                    throw expressions.refuse(item, "Give each integer case a different value in TLC's integer range.")
                }
                cases.append(.init(name: item.name.text, integer: next))
                next += 1
            }
        }
        guard !cases.isEmpty else { throw refusal }
        let encoded = try encode(declaration, cases, finite: true, raw: false)
        return Declared(type: .init(name: declaration.name.text, cases: encoded), isCaseIterable: true, isFiniteDomain: true)
    }
}
