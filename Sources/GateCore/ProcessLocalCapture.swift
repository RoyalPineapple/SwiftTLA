import SwiftSyntax
import SwiftTLACheckedModel

extension ProcessReader {
    /// A declaration in a synchronous turn can have lexical users in later
    /// turns. Determine that from the resolved sites before allocating storage.
    /// Use the same result field and handoff used by a named step.
    func captureLocals(in sites: inout [Site], order: [Int], state: Scope) throws(Refusal) {
        let siteUses = sites.map(uses)
        for index in order {
            guard let items = sites[index].region else { continue }
            let source = items.map { expressions.span($0).utf8 }
            let later = order.filter { $0 != index }.flatMap { siteUses[$0] }.filter { token in
                !source.contains { $0.contains(token.positionAfterSkippingLeadingTrivia.utf8Offset) }
            }
            var carried: [(Kept, PatternBindingSyntax)] = []
            for item in items {
                guard let variable = item.item.as(VariableDeclSyntax.self) else { continue }
                for binding in variable.bindings {
                    guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { continue }
                    let kept = Kept(identifier: pattern.identifier, conditional: false, node: Syntax(pattern), capturedLocal: true)
                    guard later.contains(where: { $0.text == kept.name && kept.visible.contains($0.positionAfterSkippingLeadingTrivia.utf8Offset) })
                    else { continue }
                    guard variable.bindingSpecifier.tokenKind == .keyword(.let), binding.initializer != nil else {
                        throw expressions.refuse(binding, "A value kept across a process suspension must be an immutable local.")
                    }
                    carried.append((kept, binding))
                }
            }
            guard let first = carried.first else { continue }
            guard carried.count == 1, sites[index].linked == nil, sites[index].kept == nil else {
                throw expressions.refuse(first.1, "This process region keeps several values across a suspension. Give them one typed value.")
            }
            let (kept, binding) = first
            var scope = state
            for prior in order {
                guard let other = sites[prior].kept, let type = sites[prior].linked?.returnType ?? sites[prior].result.given,
                      other.visible.contains(binding.positionAfterSkippingLeadingTrivia.utf8Offset) else { continue }
                _ = scope.bind(other.name, type, at: expressions.span(other.node))
            }
            // Infer the type from the same expression reader used for the turn.
            // Earlier immutable locals in that turn have ordinary Swift scope.
            var inferred: ModelType?
            for statement in items {
                if let variable = statement.item.as(VariableDeclSyntax.self) {
                    for declaration in variable.bindings {
                        guard let name = declaration.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                              let value = declaration.initializer?.value else { continue }
                        let expected = try declaration.typeAnnotation.map { annotation throws(Refusal) in
                            try TypeReader(expressions: expressions).read(annotation.type)
                        }
                        let read = try expressions.read(value, &scope, expecting: expected)
                        _ = scope.bind(name, read.type, at: expressions.span(declaration))
                        if declaration.id == binding.id { inferred = read.type; break }
                    }
                }
                if inferred != nil { break }
            }
            guard let inferred, !inferred.isOptional else {
                throw expressions.refuse(binding, "Use a supported nonoptional type for this value kept across the suspension.")
            }
            let type = binding.typeAnnotation?.type ?? SwiftProcessType.syntax(inferred)
            let reference = DeclReferenceExprSyntax(baseName: kept.identifier.trimmed)
            let returned = ReturnStmtSyntax(returnKeyword: .keyword(.return, leadingTrivia: .newline, trailingTrivia: .space),
                expression: ExprSyntax(reference))
            let body = items + [CodeBlockItemSyntax(item: .stmt(StmtSyntax(returned)))]
            sites[index].step.signature.returnClause = ReturnClauseSyntax(type: type)
            sites[index].step.body?.statements = CodeBlockItemListSyntax(body)
            sites[index].result = try result(of: sites[index].step)
            sites[index].region = body
            sites[index].kept = kept
        }
    }

    private func uses(_ site: Site) -> [TokenSyntax] {
        func tests(_ next: Next) -> [TokenSyntax] {
            switch next {
            case .test(let token, let yes, let no): [token] + tests(yes) + tests(no)
            case .enter(_, let body): tests(body)
            case .site, .finished, .loop, .advance: []
            }
        }
        let control: [TokenSyntax]
        switch site.exit {
        case .plain(let next): control = tests(next)
        case .decision(let yes, let no): control = tests(yes) + tests(no)
        }
        let nodes = (site.region ?? []).map(Syntax.init) + (site.linked.map { [Syntax($0.source.invocation.call)] } ?? [])
        let references = nodes.flatMap { node in
            node.tokens(viewMode: .sourceAccurate).filter { token in
                guard let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return false }
                return reference.parent?.as(MemberAccessExprSyntax.self)?.declName.id != reference.id
            }
        }
        return references + control + site.calls.flatMap { $0 }.flatMap(\.references)
    }
}

/// The type of a live local has already been inferred by Gate. Reconstruct
/// Swift's type syntax structurally when the writer did not spell it out.
private enum SwiftProcessType {
    static func syntax(_ type: ModelType) -> TypeSyntax {
        switch type {
        case .bool: return named("Bool")
        case .int: return named("Int")
        case .string: return named("String")
        case .range(let bounds): return generic(bounds == .closed ? "ClosedRange" : "Range", [named("Int")])
        case .set(let element): return generic("Set", [syntax(element)])
        case .array(let element): return TypeSyntax(ArrayTypeSyntax(element: syntax(element)))
        case .optional(let element): return TypeSyntax(OptionalTypeSyntax(wrappedType: syntax(element)))
        case .dictionary(let key, let value): return TypeSyntax(DictionaryTypeSyntax(key: syntax(key), value: syntax(value)))
        case .totalMap(let key, let value): return generic("TotalMap", [syntax(key), syntax(value)])
        case .identifier(let name): return generic("MemberID", [named(name)])
        case .key(let name), .recursiveEnum(let name): return named(name)
        case .record(let record):
            return record.isTuple ? generic(record.name, record.fields.map { syntax($0.type) }) : named(record.name)
        case .enumeration(let enumeration):
            if enumeration.isUnion {
                return generic("OneOf", enumeration.cases.flatMap(\.fields).map { syntax($0.type) })
            }
            return named(enumeration.name)
        }
    }

    private static func named(_ name: String) -> TypeSyntax {
        let names = name.split(separator: ".")
        var type = TypeSyntax(IdentifierTypeSyntax(name: .identifier(String(names.first ?? Substring(name)))))
        for part in names.dropFirst() {
            type = TypeSyntax(MemberTypeSyntax(baseType: type, name: .identifier(String(part))))
        }
        return type
    }

    private static func generic(_ name: String, _ types: [TypeSyntax]) -> TypeSyntax {
        let arguments = types.enumerated().map { index, type in
            GenericArgumentSyntax(argument: .type(type), trailingComma: index + 1 == types.count ? nil : .commaToken(trailingTrivia: .space))
        }
        return TypeSyntax(IdentifierTypeSyntax(name: .identifier(name),
            genericArgumentClause: GenericArgumentClauseSyntax(arguments: GenericArgumentListSyntax(arguments))))
    }
}
