import SwiftSyntax

extension Gate {
    /// An await of a method on this model. Read both the authored call and the
    /// form left after the Swift writer has removed a plain `try`.
    package struct AwaitedCall: Sendable {
        package let receiver: TokenSyntax?
        package let call: FunctionCallExprSyntax
        package let reference: DeclReferenceExprSyntax
        package var name: String { reference.baseName.identifier?.name ?? reference.baseName.text }

        fileprivate init(replacing call: FunctionCallExprSyntax, of original: AwaitedCall) {
            self.call = call
            receiver = original.receiver
            reference = original.reference
        }

        package init?(_ expression: ExprSyntax) {
            var inner = expression
            var awaited = false
            while true {
                if let attempt = inner.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil {
                    inner = attempt.expression
                } else if let wait = inner.as(AwaitExprSyntax.self) {
                    inner = wait.expression
                    awaited = true
                } else { break }
            }
            guard awaited, let call = inner.as(FunctionCallExprSyntax.self),
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
            if let direct = call.calledExpression.as(DeclReferenceExprSyntax.self) {
                receiver = nil
                reference = direct
            } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base {
                if let direct = base.as(DeclReferenceExprSyntax.self) {
                    receiver = direct.baseName.tokenKind == .keyword(.self) ? nil : direct.baseName
                } else if let qualified = base.as(MemberAccessExprSyntax.self),
                          qualified.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                    receiver = qualified.declName.baseName
                } else { return nil }
                reference = member.declName
            } else { return nil }
            guard reference.argumentNames == nil else { return nil }
            self.call = call
        }
    }

    package struct LinkedAwaitSyntax: Sendable {
        package let invocation: AwaitedCall
        package let serviceType: TypeSyntax

        package var returnTypeSyntax: TypeSyntax { associatedType("_LinkedResult_") }
        package var presentTypeSyntax: TypeSyntax { associatedType("_LinkedPresent_") }

        private func associatedType(_ prefix: String) -> TypeSyntax {
            let machine = TypeSyntax(MemberTypeSyntax(baseType: serviceType.trimmed, name: .identifier("Machine")))
            return TypeSyntax(MemberTypeSyntax(baseType: machine, name: .identifier(prefix + invocation.name)))
        }

        func replacing(arguments: LabeledExprListSyntax) -> Self {
            Self(invocation: AwaitedCall(replacing: invocation.call.with(\.arguments, arguments), of: invocation), serviceType: serviceType)
        }

        private init(invocation: AwaitedCall, serviceType: TypeSyntax) {
            self.invocation = invocation
            self.serviceType = serviceType
        }

        init(_ invocation: AwaitedCall, in declaration: StructDeclSyntax) throws(HeaderError) {
            guard let receiver = invocation.receiver,
                  let variable = declaration.memberBlock.members.compactMap({ $0.decl.as(VariableDeclSyntax.self) })
                    .first(where: { variable in
                        variable.attributes.has(Vocabulary.linked) && variable.bindings.first?.pattern
                            .as(IdentifierPatternSyntax.self)?.identifier.text == receiver.text
                    }), let binding = variable.bindings.first else {
                throw HeaderError(message: "Await a linked member's action.", source: invocation.call)
            }
            if let type = binding.typeAnnotation?.type {
                serviceType = type
            } else if let constructor = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                      let type = Self.constructorType(constructor.calledExpression) {
                serviceType = type
            } else {
                throw HeaderError(message: "Name the linked member's model type.", source: binding)
            }
            self.invocation = invocation
        }

        private static func constructorType(_ expression: ExprSyntax) -> TypeSyntax? {
            if let name = expression.as(DeclReferenceExprSyntax.self) {
                return TypeSyntax(IdentifierTypeSyntax(name: name.baseName))
            }
            if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base, let owner = constructorType(base) {
                return TypeSyntax(MemberTypeSyntax(baseType: owner, name: member.declName.baseName))
            }
            if let generic = expression.as(GenericSpecializationExprSyntax.self), let bare = constructorType(generic.expression) {
                if let identifier = bare.as(IdentifierTypeSyntax.self) {
                    return TypeSyntax(identifier.with(\.genericArgumentClause, generic.genericArgumentClause))
                }
                if let member = bare.as(MemberTypeSyntax.self) {
                    return TypeSyntax(member.with(\.genericArgumentClause, generic.genericArgumentClause))
                }
            }
            return nil
        }
    }

    package static func linkedAwaits(in body: some SyntaxProtocol) -> [AwaitedCall] {
        AwaitedCalls(in: body).linked
    }

    /// The process and its procedures share this inventory with the authoring
    /// checks. An argument in `await consume(other())` is not itself awaited.
    final class AwaitedCalls: SyntaxVisitor {
        private(set) var names: Set<String> = []
        private(set) var linked: [AwaitedCall] = []
        private(set) var foundAwait = false
        private(set) var output: FunctionCallExprSyntax?
        private(set) var calls: Set<SyntaxIdentifier> = []

        init(in body: some SyntaxProtocol) {
            super.init(viewMode: .sourceAccurate)
            walk(body)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if output == nil, let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "outputs" {
                output = node
            }
            return .visitChildren
        }

        override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
            foundAwait = true
            if let invocation = AwaitedCall(ExprSyntax(node)), calls.insert(invocation.call.id).inserted {
                if invocation.receiver == nil { names.insert(invocation.name) } else { linked.append(invocation) }
            }
            return .visitChildren
        }
    }
}

extension Gate {
    /// Swift's conditional `condition ? then : else`. The parse leaves it in a flat operator sequence; `?:` binds
    /// looser than every operator the model language reads, so the condition is everything before the first `?`.
    package static func swiftConditional(_ expression: ExprSyntax) -> (condition: ExprSyntax, then: ExprSyntax, else: ExprSyntax)? {
        if let ternary = expression.as(TernaryExprSyntax.self) {
            return (ternary.condition, ternary.thenExpression, ternary.elseExpression)
        }
        guard let sequence = expression.as(SequenceExprSyntax.self) else { return nil }
        let elements = Array(sequence.elements)
        guard let index = elements.firstIndex(where: { $0.is(UnresolvedTernaryExprSyntax.self) }),
              index > 0, index < elements.count - 1,
              let ternary = elements[index].as(UnresolvedTernaryExprSyntax.self) else { return nil }
        func joined(_ part: ArraySlice<ExprSyntax>) -> ExprSyntax? {
            guard let first = part.first else { return nil }
            return part.count == 1 ? first : ExprSyntax(SequenceExprSyntax(elements: ExprListSyntax(Array(part))))
        }
        guard let condition = joined(elements[..<index]), let otherwise = joined(elements[(index + 1)...]) else { return nil }
        return (condition, ternary.thenExpression, otherwise)
    }

    /// Optional step results are either constructors, conditional returns, or
    /// values whose type determines whether Swift promotes them to an optional.
    package enum OptionalValue {
        case absent
        case present(ExprSyntax)
        case conditional(ExprSyntax, then: ExprSyntax, else: ExprSyntax)

        package init?(_ expression: ExprSyntax) {
            if let group = expression.as(TupleExprSyntax.self), group.elements.count == 1,
               let only = group.elements.first, only.label == nil {
                guard let inner = Self(only.expression) else { return nil }
                self = inner
                return
            }
            if let branch = Gate.swiftConditional(expression) {
                self = .conditional(branch.condition, then: branch.then, else: branch.else)
                return
            }
            if let branch = expression.as(IfExprSyntax.self), branch.conditions.count == 1,
               case .expression(let condition)? = branch.conditions.first?.condition,
               branch.body.statements.count == 1, let yes = branch.body.statements.first?.item.as(ExprSyntax.self),
               case .codeBlock(let other)? = branch.elseBody, other.statements.count == 1,
               let no = other.statements.first?.item.as(ExprSyntax.self) {
                self = .conditional(condition, then: yes, else: no)
                return
            }
            if expression.is(NilLiteralExprSyntax.self) {
                self = .absent
                return
            }
            if let member = expression.as(MemberAccessExprSyntax.self), member.base == nil,
               member.declName.argumentNames == nil, member.declName.baseName.text == "none" {
                self = .absent
                return
            }
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base == nil,
                  member.declName.argumentNames == nil, member.declName.baseName.text == "some",
                  call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
            self = .present(argument.expression)
        }
    }

    /// Read the two return forms of a Progress step before checking the payload.
    enum ProgressReturn {
        case pending
        case completed(ExprSyntax?)

        init?(_ expression: ExprSyntax) {
            if let member = expression.as(MemberAccessExprSyntax.self), member.base == nil,
               member.declName.argumentNames == nil, member.declName.baseName.text == "pending" {
                self = .pending
                return
            }
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.base == nil, member.declName.argumentNames == nil, member.declName.baseName.text == "completed",
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, call.arguments.count <= 1,
                  call.arguments.first?.label == nil else { return nil }
            self = .completed(call.arguments.first?.expression)
        }
    }
}
