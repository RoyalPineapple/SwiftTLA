import SwiftSyntax
import SwiftTLACheckedModel

extension ProcessReader {
    /// A declaration in a synchronous turn can have lexical users in later
    /// turns. Determine that from the resolved sites before allocating storage.
    /// Use the same result field and handoff used by a named step.
    func captureLocals(in sites: inout [Site], order: [Int], state: Scope) throws(Refusal) {
        let siteUses = sites.map(uses)
        let lexical = ProcessLexicalBindings(in: declaration)
        for index in order {
            guard let items = sites[index].region else { continue }
            let source = items.map { expressions.span($0).utf8 }
            let later = (order.filter { $0 != index }.flatMap { siteUses[$0] } + controlUses(sites[index])).filter { token in
                !source.contains { $0.contains(token.positionAfterSkippingLeadingTrivia.utf8Offset) }
            }
            var carried: [(Kept, PatternBindingSyntax)] = []
            for item in items {
                guard let variable = item.item.as(VariableDeclSyntax.self) else { continue }
                for binding in variable.bindings {
                    guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { continue }
                    let kept = Kept(identifier: pattern.identifier, conditional: false, node: Syntax(pattern), capturedLocal: true)
                    guard later.contains(where: { lexical.resolves($0, to: kept) }) else { continue }
                    guard variable.bindingSpecifier.tokenKind == .keyword(.let), binding.initializer != nil else {
                        throw expressions.refuse(binding, "A value kept across a process suspension must be an immutable local.")
                    }
                    carried.append((kept, binding))
                }
            }
            guard !carried.isEmpty else { continue }
            guard sites[index].linked != nil || sites[index].result.given == nil else {
                throw expressions.refuse(carried[0].1, "A region that can finish early must keep its values after the suspension.")
            }
            var scope = state
            for prior in order {
                let at = carried[0].1.positionAfterSkippingLeadingTrivia.utf8Offset
                if let other = sites[prior].kept, let type = sites[prior].linked?.returnType ?? sites[prior].result.given,
                   other.visible.contains(at) {
                    let payload: ModelType
                    if other.conditional, case .optional(let wrapped) = type { payload = wrapped } else { payload = type }
                    _ = scope.bind(other.name, payload, at: expressions.span(other.node))
                }
                for capture in sites[prior].captures where capture.kept.visible.contains(at) {
                    _ = scope.bind(capture.kept.name, capture.type, at: expressions.span(capture.kept.node))
                }
            }
            let statements = StmtReader(expressions: expressions)
            var resolved: [(Kept, ModelType, TypeSyntax)] = []
            for item in items {
                if let variable = item.item.as(VariableDeclSyntax.self) {
                    _ = try statements.statement(item, &scope)
                    for declaration in variable.bindings {
                        guard let (kept, binding) = carried.first(where: { $0.1.id == declaration.id }),
                              let checked = scope.reference(kept.name, at: expressions.span(binding)) else { continue }
                        let type = binding.typeAnnotation?.type ?? SwiftProcessType.syntax(checked.type)
                        resolved.append((kept, checked.type, type))
                    }
                }
                if resolved.count == carried.count { break }
            }
            guard resolved.count == carried.count else {
                throw expressions.refuse(carried[0].1, "This process local has no resolved type.")
            }
            let shape = Self.capturedPayload(resolved)
            let returned = ReturnStmtSyntax(returnKeyword: .keyword(.return, leadingTrivia: .newline, trailingTrivia: .space),
                expression: shape.expression)
            let body = items + [CodeBlockItemSyntax(item: .stmt(StmtSyntax(returned)))]
            sites[index].step.signature.returnClause = ReturnClauseSyntax(type: shape.type)
            sites[index].step.body?.statements = CodeBlockItemListSyntax(body)
            let signature: Gate.StepResult
            do { signature = try .read(sites[index].step, in: declaration) } catch {
                throw expressions.refuse(error.source, error.message)
            }
            sites[index].result = .init(signature: signature, given: shape.modelType)
            sites[index].region = body
            sites[index].captures = zip(resolved, shape.paths).map { pair, path in
                Capture(kept: pair.0, type: pair.1, syntax: pair.2, path: path)
            }

        }
    }

    private static func capturedPayload(
        _ values: [(Kept, ModelType, TypeSyntax)]
    ) -> (type: TypeSyntax, modelType: ModelType, expression: ExprSyntax, paths: [[Int]]) {
        let first = values[0]
        let reference = ExprSyntax(DeclReferenceExprSyntax(baseName: first.0.identifier.trimmed))
        guard values.count > 1 else { return (first.2, first.1, reference, [[]]) }
        let tail = capturedPayload(Array(values.dropFirst()))
        let type = SwiftProcessType.generic("Pair", [first.2, tail.type], module: "SwiftTLA")
        let callee = MemberAccessExprSyntax(base: ExprSyntax(DeclReferenceExprSyntax(baseName: .identifier("SwiftTLA"))),
            declName: DeclReferenceExprSyntax(baseName: .identifier("Pair")))
        let arguments = LabeledExprListSyntax([
            LabeledExprSyntax(label: .identifier("first"), colon: .colonToken(trailingTrivia: .space), expression: reference,
                trailingComma: .commaToken(trailingTrivia: .space)),
            LabeledExprSyntax(label: .identifier("second"), colon: .colonToken(trailingTrivia: .space), expression: tail.expression)
        ])
        let expression = ExprSyntax(FunctionCallExprSyntax(calledExpression: ExprSyntax(callee),
            leftParen: .leftParenToken(), arguments: arguments, rightParen: .rightParenToken()))
        let modelType = ModelType.record(.init(tuple: "Pair", fields: [
            .init(name: "first", type: first.1), .init(name: "second", type: tail.modelType)
        ]))
        return (type, modelType, expression, [[0]] + tail.paths.map { [1] + $0 })
    }

    private func controlUses(_ site: Site) -> [TokenSyntax] {
        func tests(_ next: Next) -> [TokenSyntax] {
            switch next {
            case .test(let token, let yes, let no): [token] + tests(yes) + tests(no)
            case .enter(_, let body): tests(body)
            case .site, .finished, .loop, .advance: []
            }
        }
        switch site.exit {
        case .plain(let next): return tests(next)
        case .decision(let yes, let no): return tests(yes) + tests(no)
        }
    }

    private func uses(_ site: Site) -> [TokenSyntax] {
        let nodes = (site.region ?? []).map(Syntax.init) + (site.linked.map { [Syntax($0.source.invocation.call)] } ?? [])
        let references = nodes.flatMap { node in
            node.tokens(viewMode: .sourceAccurate).filter { token in
                guard let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return false }
                return reference.parent?.as(MemberAccessExprSyntax.self)?.declName.id != reference.id
            }
        }
        return references + controlUses(site) + site.calls.flatMap { $0 }.flatMap(\.references)
    }
}

/// A later reference to a same-spelled, inner declaration does not make an
/// outer binding live. Resolve each occurrence to the declaration whose
/// lexical scope contains it and whose declaration is innermost/latest.
final class ProcessLexicalBindings: SyntaxVisitor {
    private var bindings: [Gate.ProcessBinding] = []

    init(in declaration: StructDeclSyntax) {
        super.init(viewMode: .sourceAccurate)
        walk(declaration)
    }

    override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
        bindings.append(.init(identifier: node.identifier, conditional: false, node: Syntax(node)))
        return .visitChildren
    }

    private func innermost(_ token: TokenSyntax) -> Gate.ProcessBinding? {
        let location = token.positionAfterSkippingLeadingTrivia.utf8Offset
        return bindings.filter { $0.name == token.text && $0.visible.contains(location) }.max {
            $0.visible.lowerBound < $1.visible.lowerBound
        }
    }

    func isLocal(_ token: TokenSyntax) -> Bool { innermost(token) != nil }

    func resolves(_ token: TokenSyntax, to binding: Gate.ProcessBinding) -> Bool {
        innermost(token)?.identifier.id == binding.identifier.id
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

    static func generic(_ name: String, _ types: [TypeSyntax], module: String? = nil) -> TypeSyntax {
        let arguments = types.enumerated().map { index, type in
            GenericArgumentSyntax(argument: .type(type), trailingComma: index + 1 == types.count ? nil : .commaToken(trailingTrivia: .space))
        }
        let clause = GenericArgumentClauseSyntax(arguments: GenericArgumentListSyntax(arguments))
        if let module {
            return TypeSyntax(MemberTypeSyntax(baseType: named(module), name: .identifier(name), genericArgumentClause: clause))
        }
        return TypeSyntax(IdentifierTypeSyntax(name: .identifier(name), genericArgumentClause: clause))
    }
}
