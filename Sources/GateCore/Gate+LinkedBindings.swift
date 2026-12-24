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
    package static func linkedConstructors(in owner: StructDeclSyntax, copies role: String, of model: String) -> [FunctionCallExprSyntax] {
        let visitor = CopyWrites(role: role, model: model)
        visitor.walk(owner.memberBlock)
        return visitor.calls
    }

    /// The constructors the `@TLAModel` macro reads for linked copies: `$role.insert(Model(...), forKey: id)`. The gate
    /// reads every change to the role with `linkedConstructors(in:copies:of:)` and refuses the ones not in place.
    package static func linkedConstructors(in owner: StructDeclSyntax, copies role: String) -> [FunctionCallExprSyntax] {
        let visitor = CopyConstructors(role: role)
        visitor.walk(owner.memberBlock)
        return visitor.calls
    }

    private final class CopyConstructors: SyntaxVisitor {
        let door: String
        var calls: [FunctionCallExprSyntax] = []

        init(role: String) {
            door = "$" + role
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard let access = node.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "insert",
                  let base = access.base, let constructor = node.arguments.first?.expression.as(FunctionCallExprSyntax.self)
            else { return .visitChildren }
            if base.as(DeclReferenceExprSyntax.self)?.baseName.text == door ||
                (base.as(MemberAccessExprSyntax.self)?.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self)
                 && base.as(MemberAccessExprSyntax.self)?.declName.baseName.text == door) {
                calls.append(constructor)
            }
            return .visitChildren
        }
    }

    /// The places that change `role` other than by a constructor of `model` written in place (`role[id] = Model(...)`,
    /// `$role.insert(Model(...), forKey: id)`) or by taking a copy out (`role[id] = nil`, `$role.removeValue(forKey:)`).
    /// A copy's routes come from those constructor calls alone, so a copy put in any other way, such as
    /// `let made = Model(...); role[id] = made`, `role.merge(...)` or `role = all`, could carry another service's
    /// route than the one checked. Reading the copies is not a change.
    package static func indirectCopyWrites(in owner: StructDeclSyntax, copies role: String, of model: String) -> [Syntax] {
        let visitor = CopyWrites(role: role, model: model)
        visitor.walk(owner.memberBlock)
        return visitor.indirect
    }

    /// The refusal of a change to a copies role that is not in place.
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

        /// A constructor of the copy's model written in place, in parentheses or not.
        private func constructor(_ value: ExprSyntax) -> FunctionCallExprSyntax? {
            var value = value
            while let tuple = value.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
                  only.label == nil {
                value = only.expression
            }
            guard let call = value.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  call.additionalTrailingClosures.isEmpty,
                  call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == model else { return nil }
            return call
        }

        private func isNil(_ value: ExprSyntax) -> Bool {
            var value = value
            while let tuple = value.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first {
                value = only.expression
            }
            return value.is(NilLiteralExprSyntax.self)
        }

        /// A value put into the role under one id.
        private func put(_ value: ExprSyntax, at site: Syntax) {
            if let call = constructor(value) {
                calls.append(call)
            } else if !isNil(value) {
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
                if let subscripted = parent.as(SubscriptCallExprSyntax.self), subscripted.calledExpression.id == top.id {
                    if top.id == named.id {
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
            let passed = top.parent?.is(InOutExprSyntax.self) == true
            if let write = assigned(to: top) {
                if let keyed, top.id == keyed.id, let value = write.value {
                    put(value, at: write.whole)
                } else if !intoCopy {
                    indirect.append(write.whole)
                }
            } else if passed, !intoCopy {
                indirect.append(Syntax(top))
            }
            return .skipChildren
        }
    }
}
