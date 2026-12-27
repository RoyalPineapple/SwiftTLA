import SwiftSyntax

extension Gate {
    /// Resolve references at the constructor, before either backend builds the owner's wiring.
    package struct LinkedBinding {
        package let label: String
        package let target: String
        package let path: KeyPathExprSyntax

        package init?(_ argument: LabeledExprSyntax) {
            guard let label = argument.label?.text, let path = argument.expression.as(KeyPathExprSyntax.self),
                  path.root?.trimmedDescription == "Self", path.components.count == 1,
                  let target = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self)?.declName.baseName.text,
                  target.hasPrefix("$") else { return nil }
            self.label = label
            self.target = String(target.dropFirst())
            self.path = path
        }
    }

    /// The caller checks each constructor against the declared service types. A copy's
    /// ID varies at runtime, but every construction of the role uses its declared routes.
    /// Linked copies are made by `$role.insert(Model(...), forKey: id)`, owned ones by `role[id] = Model(...)`.
    package static func copyWrites(in owner: StructDeclSyntax, copies role: String, of model: String)
        -> (constructors: [FunctionCallExprSyntax], indirect: Syntax?) {
        let visitor = CopyWrites(role: role, model: model)
        visitor.walk(owner.memberBlock)
        return (visitor.calls, visitor.indirect.first)
    }

    /// A copy created elsewhere can carry a different service binding from the one checked.
    package static func inPlaceCopies(_ role: String, of model: String) -> String {
        "Put a copy into `\(role)` only by calling `\(model)(...)` in place, as `\(role)[id] = \(model)(...)` or "
            + "`$\(role).insert(\(model)(...), forKey: id)`, so its service bindings are the ones checked."
    }

    private final class CopyWrites: SyntaxVisitor {
        let role: String
        let model: String
        var calls: [FunctionCallExprSyntax] = []
        var indirect: [Syntax] = []

        /// The `Dictionary` methods that can put a value in. The rest read it or take copies out.
        private static let putting: Set<String> = ["merge", "updateValue"]

        init(role: String, model: String) {
            self.role = role
            self.model = model
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        /// The expression that names the role here, `role` or `self.role`, or nil.
        private func mention(_ node: DeclReferenceExprSyntax, _ name: String) -> ExprSyntax? {
            guard node.baseName.text == name, node.argumentNames == nil else { return nil }
            if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id {
                // `x.role` names the role only on `self`.
                guard member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else { return nil }
                return ExprSyntax(member)
            }
            return ExprSyntax(node)
        }

        /// A parenthesized value and the value it encloses have the same routes.
        private func unwrapped(_ expression: ExprSyntax) -> ExprSyntax {
            var value = expression
            while let tuple = value.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
                  only.label == nil {
                value = only.expression
            }
            return value
        }

        /// A value put into the role under one id.
        private func put(_ value: ExprSyntax, at site: Syntax) {
            let value = unwrapped(value)
            if let call = value.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
               call.additionalTrailingClosures.isEmpty,
               call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == model {
                calls.append(call)
            } else if !value.is(NilLiteralExprSyntax.self) {
                indirect.append(site)
            }
        }

        /// What is assigned to `target`, if `target` is the left side of an assignment: before operators are folded,
        /// the rest of the sequence; after, the right operand.
        private func assigned(to target: ExprSyntax) -> (value: ExprSyntax?, whole: Syntax)? {
            if let infix = target.parent?.as(InfixOperatorExprSyntax.self), infix.leftOperand.id == target.id {
                guard infix.operator.is(AssignmentExprSyntax.self) || infix.operator.as(BinaryOperatorExprSyntax.self)
                    .map({ $0.operator.text.hasSuffix("=") && !["==", "!=", "<=", ">=", "==="].contains($0.operator.text) })
                    == true else { return nil }
                return (infix.operator.is(AssignmentExprSyntax.self) ? infix.rightOperand : nil, Syntax(infix))
            }
            guard let list = target.parent?.as(ExprListSyntax.self), let sequence = list.parent?.as(SequenceExprSyntax.self),
                  list.first?.id == target.id else { return nil }
            let elements = Array(list)
            guard elements.count >= 3 else { return nil }
            if elements[1].is(AssignmentExprSyntax.self) {
                return (elements.count == 3 ? elements[2] : nil, Syntax(sequence))
            }
            if let op = elements[1].as(BinaryOperatorExprSyntax.self), op.operator.text.hasSuffix("="),
               !["==", "!=", "<=", ">=", "==="].contains(op.operator.text) {
                return (nil, Syntax(sequence))
            }
            return nil
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            if let named = mention(node, "$" + role) {
                // `$role.insert(value, forKey:)` puts a copy; every other use of the door sends, reads or removes.
                if let access = named.parent?.as(MemberAccessExprSyntax.self), access.base?.id == named.id,
                   access.declName.baseName.text == "insert",
                   let call = access.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == access.id {
                    if let value = call.arguments.first?.expression { put(value, at: Syntax(call)) }
                }
                return .skipChildren
            }
            guard let named = mention(node, role) else { return .skipChildren }
            // Climb what is made of the role: `role[id]`, `role[id]?`, `role.values`, `role[id]?.member`.
            var top = named
            var keyed: SubscriptCallExprSyntax?
            var intoCopy = false
            while let parent = top.parent {
                if let argument = parent.as(LabeledExprSyntax.self), argument.label == nil,
                   let tuple = argument.parent?.parent?.as(TupleExprSyntax.self), tuple.elements.count == 1 {
                    top = ExprSyntax(tuple)
                } else if let subscripted = parent.as(SubscriptCallExprSyntax.self), subscripted.calledExpression.id == top.id {
                    if unwrapped(top).id == named.id {
                        // `role[id, default: M(...)]` can put a copy in.
                        guard subscripted.arguments.count == 1, subscripted.arguments.first?.label == nil else {
                            indirect.append(Syntax(subscripted))
                            return .skipChildren
                        }
                        keyed = subscripted
                    }
                    top = ExprSyntax(subscripted)
                } else if let chained = parent.as(OptionalChainingExprSyntax.self) {
                    top = ExprSyntax(chained)
                } else if let forced = parent.as(ForceUnwrapExprSyntax.self) {
                    top = ExprSyntax(forced)
                } else if let access = parent.as(MemberAccessExprSyntax.self), access.base?.id == top.id {
                    if keyed == nil, Self.putting.contains(access.declName.baseName.text) {
                        indirect.append(Syntax(access))
                        return .skipChildren
                    }
                    if keyed != nil { intoCopy = true }
                    top = ExprSyntax(access)
                } else {
                    break
                }
            }
            // A write through what the climb reached: in place into one id, or below a copy, which changes the copy
            // and not which copies there are. Any other write puts or moves copies some other way.
            if let write = assigned(to: top) {
                if let keyed, unwrapped(top).id == keyed.id, let value = write.value {
                    put(value, at: write.whole)
                } else if !intoCopy {
                    indirect.append(write.whole)
                }
            } else if top.parent?.is(InOutExprSyntax.self) == true, !intoCopy {
                indirect.append(Syntax(top))
            }
            return .skipChildren
        }
    }
}
