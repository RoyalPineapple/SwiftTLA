import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    static func refinementTarget(_ type: TypeSyntax) -> String? {
        if let simple = type.as(IdentifierTypeSyntax.self), simple.genericArgumentClause == nil { return simple.name.text }
        guard let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
              let owner = refinementTarget(member.baseType) else { return nil }
        return owner + "." + member.name.text
    }

    /// Resolve the declaration before sibling lookup. A macro can generate the
    /// mapping even when only the module reader can check its target's fields.
    package struct RefinementDeclaration: Sendable {
        package struct Field: Sendable {
            package let label: String
            package let projected: Bool
            package let member: String?

            /// The module reader uses folded expressions. The macro uses the
            /// original arguments, in the same order, for generated Swift.
            package func value(in argument: LabeledExprSyntax) -> ExprSyntax? {
                if !projected { return argument.expression }
                return argument.expression.as(FunctionCallExprSyntax.self)?.arguments.first?.expression
            }
        }

        package let name: Name
        package let target: String
        package let behavior: Model.Refinement.Behavior
        package let fields: [Field]
        package struct Binding {
            package let declaration: RefinementDeclaration
            package let variable: VariableDeclSyntax
            package let call: FunctionCallExprSyntax
        }

        package func bind(to property: VariableDeclSyntax) -> Binding? {
            guard let call = Self.expression(in: property)?.as(FunctionCallExprSyntax.self),
                  call.arguments.count == fields.count else { return nil }
            return Binding(declaration: self, variable: property, call: call)
        }

        package var formalName: String { name.tla ?? name.unescapedSwift }

        static func expression(in variable: VariableDeclSyntax) -> ExprSyntax? {
            guard case .getter(let body)? = variable.bindings.first?.accessorBlock?.accessors,
                  body.count == 1, let item = body.first?.item else { return nil }
            return item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression
        }

        init(_ declaration: DeclSyntax, mark: AttributeSyntax) throws(HeaderError) {
            guard let property = declaration.as(VariableDeclSyntax.self), property.bindingSpecifier.text == "var",
                  !property.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
                  property.bindings.count == 1, let binding = property.bindings.first,
                  let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let result = binding.typeAnnotation?.type, let expression = Self.expression(in: property) else {
                throw HeaderError(message: "A refinement is `@Refinement var name: Model { Model(setting: value, field: value) }`.",
                    source: declaration)
            }
            guard let target = Gate.refinementTarget(result), let call = expression.as(FunctionCallExprSyntax.self),
                  call.calledExpression.trimmedDescription == target, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
                throw HeaderError(message: "Construct the declared refinement type directly with every setting and state property, "
                    + "as in `Target(limit: limit, count: value)`.", source: result)
            }
            self.target = target
            let names = try Gate.spellings(property.attributes, acceptsLabel: true)
            name = Name(identifier.text, tla: names.formal, displayLabel: names.label)
            if let arguments = mark.argumentList, let argument = arguments.first {
                if argument.label == nil, let literal = argument.expression.as(StringLiteralExprSyntax.self) {
                    let written = String(reflecting: literal.representedLiteralValue ?? "X")
                    throw HeaderError(message: "Name the claim by its property. Write `@TLAName(\(written))` to give it "
                        + "another name in TLA+.", source: mark)
                }
                guard arguments.count == 1, argument.label?.text == "behavior",
                      let access = argument.expression.as(MemberAccessExprSyntax.self), access.base == nil,
                      let selection = Model.Refinement.Behavior(rawValue: access.declName.baseName.text) else {
                    throw HeaderError(message: "Choose `.specification` or `.initialAndNext` for the refinement's behavior.", source: arguments)
                }
                behavior = selection
            } else {
                behavior = .specification
            }
            var seen = Set<String>()
            fields = try call.arguments.map { argument throws(HeaderError) in
                guard let label = argument.label?.identifier?.name, seen.insert(label).inserted else {
                    throw HeaderError(message: "Supply each refinement field once with its Swift label.", source: argument)
                }
                guard let (_, projected) = Gate.refinementArgument(argument.expression) else {
                    throw HeaderError(message: "Give `formalProjection` one field value.", source: argument)
                }
                return Field(label: label, projected: projected, member: Gate.refinementMember(argument.expression))
            }
        }
    }

    /// The public fields and hidden control state of a held machine travel together.
    /// Both readers use the same reference even with parentheses or an explicit self.
    private static func refinementMember(_ expression: ExprSyntax) -> String? {
        var value = expression
        while let tuple = value.as(TupleExprSyntax.self), tuple.elements.count == 1,
            let only = tuple.elements.first, only.label == nil {
            value = only.expression
        }
        let name: TokenSyntax
        if let reference = value.as(DeclReferenceExprSyntax.self) {
            name = reference.baseName
        } else if let access = value.as(MemberAccessExprSyntax.self), access.base?.trimmedDescription == "self" {
            name = access.declName.baseName
        } else { return nil }
        return name.identifier?.name ?? name.text
    }

    /// Systems run the authored getter. Only the single-machine emitter replaces
    /// formalProjection with a conversion, so never execute the placeholder in a system.
    package static func systemProjection(in call: FunctionCallExprSyntax) -> (ExprSyntax, String)? {
        for token in call.arguments.tokens(viewMode: .sourceAccurate) where token.text == "formalProjection" {
            guard let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { continue }
            let callee = reference.parent?.as(MemberAccessExprSyntax.self).map(ExprSyntax.init) ?? ExprSyntax(reference)
            if let invocation = callee.parent?.as(FunctionCallExprSyntax.self),
                invocation.calledExpression.id == callee.id, ["formalProjection", "SwiftTLA.formalProjection"].contains(callee.trimmedDescription) {
                return (callee, "A refinement on a model with members must pass Swift values directly. Remove `formalProjection`.")
            }
        }
        return nil
    }

    /// A projected value is written in the source model's types. The receiving field
    /// determines the type of the conversion.
    private static func refinementArgument(_ expression: ExprSyntax) -> (ExprSyntax, Bool)? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              ["formalProjection", "SwiftTLA.formalProjection"].contains(call.calledExpression.trimmedDescription)
        else { return (expression, false) }
        guard call.arguments.count == 1, let first = call.arguments.first,
              first.label == nil, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        return (first.expression, true)
    }
}

extension ExprReader {
    /// Resolve formal labels through the target's actual position cases. A lookup of an
    /// unknown label has the same definedness obligation as an ordinary dictionary read.
    func mappedPositions(_ expression: ExprSyntax, labels source: ExprSyntax?, to type: ModelType, scope: inout Scope) throws(Refusal) -> Expr {
        guard case .dictionary(let key, .enumeration(let positions)) = type,
              let source else {
            throw refuse(expression, "Map each process to a step label with `position: SwiftTLA.formalProjection(labels)`.")
        }
        let labels = try read(source, &scope)
        guard labels.type.mapTypes?.key == key, labels.type.mapTypes?.value == .string else {
            throw refuse(expression, "Supply one step label for each process in the simpler model.")
        }
        let at = span(expression)
        return try scope.block { scope throws(Refusal) in
            let id = scope.bind("processID", key, at: at)
            return try malformed(expression) { () throws(Expr.Malformed) in
                var entries: [(key: Expr, value: Expr)] = []
                for (index, item) in positions.cases.enumerated() {
                    entries.append((.string(item.text, at: at), try .enumCase(positions, index, at: at)))
                }
                let table = try Expr.dictionaryLiteral(entries, key: .string, value: .enumeration(positions), at: at)
                let keys = try Expr.apply(.dictKeys, [labels], at: at)
                let label = try Expr.apply(.dictValue, [labels, .local(id, key, at: at)], at: at)
                let position = try Expr.apply(.dictValue, [table, label], at: at)
                return try .dictionaryFrom(id, over: keys, value: position, at: at)
            }
        }
    }
}
