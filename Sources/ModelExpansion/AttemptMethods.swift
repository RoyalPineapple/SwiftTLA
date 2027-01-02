import SwiftBasicFormat
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompilerSupport
import SwiftTLACompiler
import enum SwiftTLAGateCore.Gate

/// Keep the author's signature, including parameter wrappers and access control.
/// Both a direct Swift call and a checked call enter the same implementation.
public protocol AttemptExpansion: BodyMacro {}

extension AttemptExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        providingBodyFor declaration: some DeclSyntaxProtocol & WithOptionalCodeBlockSyntax,
        in context: some MacroExpansionContext
    ) throws -> [CodeBlockItemSyntax] {
        guard let method = declaration.as(FunctionDeclSyntax.self), let body = method.body else { return [] }
        GeneratedProcessWords.diagnose(body, outside: context.lexicalContext, in: context)
        var arguments = method.signature.parameterClause.parameters.map { parameter in
            let label = parameter.firstName.text == "_" ? "" : parameter.firstName.text + ": "
            let address = parameter.type.firstToken(viewMode: .sourceAccurate)?.text == "inout" ? "&" : ""
            return label + address + (parameter.secondName ?? parameter.firstName).text
        }
        arguments += ["_swiftTLAChoices: nil", "_swiftTLAAssertions: nil"]
        let attempt = method.signature.effectSpecifiers?.throwsClause == nil ? "" : "try "
        return ["return \(raw: attempt)self.\(method.name.trimmed)(\(raw: arguments.joined(separator: ", ")))"]
    }
}

package enum AttemptMethods {
    package static func attribute(for method: FunctionDeclSyntax, in model: some DeclGroupSyntax) -> AttributeSyntax? {
        guard eligible(method) else { return nil }
        guard forced(method) || Plan(model).includes(method) else { return nil }
        return "@_TLAAttempt"
    }

    /// The model's `Set` fields, as the gate resolved their types. `first` on one of them is a pick in the check's copy
    /// of an action; the gate lowers the same `first` to TLA+'s `\E` by the same answer.
    package static func setFields(_ checked: Gate.DeclarationResult?) -> Set<String>? {
        guard let model = checked?.model else { return nil }
        return Set(model.fields.compactMap { field in
            // By the name SwiftSyntax looks up: `` `waiting` `` is `waiting`.
            if case .set = field.type { field.name.unescapedSwift } else { nil }
        })
    }

    package static func members(
        in model: some DeclGroupSyntax, setFields: Set<String>?, context: some MacroExpansionContext
    ) -> [DeclSyntax] {
        var plan = Plan(model)
        plan.roles.unordered = setFields
        let writer = Writer(plan: plan, context: context)
        return model.memberBlock.members.compactMap { item in
            if let method = item.decl.as(FunctionDeclSyntax.self),
               method.signature.effectSpecifiers?.asyncSpecifier == nil,
               plan.includes(method) || plan.reads.contains(method.name.sourceIdentifierName) {
                return DeclSyntax(writer.implementation(method))
            }
            guard let binding = item.decl.as(VariableDeclSyntax.self)?.bindings.first,
                  let field = binding.pattern.as(IdentifierPatternSyntax.self),
                  plan.reads.contains(field.identifier.sourceIdentifierName),
                  let result = binding.typeAnnotation?.type, let accessors = binding.accessorBlock else { return nil }
            let statements: CodeBlockItemListSyntax
            switch accessors.accessors {
            case .getter(let values): statements = values
            case .accessors(let list):
                guard let getter = list.first?.body else { return nil }
                statements = getter.statements
            }
            let block = CodeBlockSyntax(statements: writer.visit(statements))
            let body = plan.reads.rewriting(block.statements)
            return """
            func _swiftTLARead_\(raw: field.identifier.sourceIdentifierName)(_swiftTLAChoices: SwiftTLA.ChoiceScript?,
                                                                          _swiftTLAAssertions: SwiftTLA._AuthoredAssertions?) -> \(result.trimmed) {
                \(body)
            }
            """
        }
    }

    package static func implicit(
        _ method: FunctionDeclSyntax, in model: some DeclGroupSyntax, setFields: Set<String>?, context: some MacroExpansionContext
    ) -> FunctionDeclSyntax {
        var plan = Plan(model)
        plan.roles.unordered = setFields
        return Writer(plan: plan, context: context).implementation(method)
    }

    private static func eligible(_ method: FunctionDeclSyntax) -> Bool {
        method.body != nil && method.signature.effectSpecifiers?.asyncSpecifier == nil
            && !method.attributes.contains {
                guard let attribute = $0.as(AttributeSyntax.self),
                      let name = SourceDeclarationTypes.attributeName(attribute) else { return false }
                return ModelWord.claimMarks.contains(name) || name == "Process"
            }
    }

    private static func forced(_ method: FunctionDeclSyntax) -> Bool {
        method.attributes.contains {
            guard let attribute = $0.as(AttributeSyntax.self),
                  let name = SourceDeclarationTypes.attributeName(attribute) else { return false }
            return name == "Action" || name == "Step" || name == "Outputs"
        }
    }

    private struct Roles {
        let owner: String?
        var owned = Set<String>()
        var copies = Set<String>()
        var services = Set<String>()
        var linked = Set<String>()
        /// The model's `Set` fields, as the gate resolved them (`AttemptMethods.setFields`). `first` on one is a pick.
        /// Nil when the gate read no model here: then every stored field's `first` goes through an overload that picks
        /// when Swift's type is a `Set`.
        var unordered: Set<String>? = []
        /// The model's own stored fields, by the name SwiftSyntax looks up.
        var stored = Set<String>()

        init(_ model: some DeclGroupSyntax) {
            owner = model.as(StructDeclSyntax.self)?.name.sourceIdentifierName
            for item in model.memberBlock.members {
                guard let variable = item.decl.as(VariableDeclSyntax.self) else { continue }
                if let service = Gate.ServiceProperty(variable) { services.insert(service.name) }
                if let field = Gate.StoredProperty(item), !field.isMember { stored.insert(field.identifier.sourceIdentifierName) }
                guard let field = Gate.StoredProperty(item), field.isMember else { continue }
                if variable.attributes.contains(where: {
                    $0.as(AttributeSyntax.self).flatMap(SourceDeclarationTypes.attributeName) == "Owned"
                }) {
                    if Gate.copyModel(in: field.binding) == nil { owned.insert(field.name) } else { copies.insert(field.name) }
                } else {
                    linked.insert("$" + field.name)
                }
            }
        }

        func localName(_ callee: ExprSyntax) -> String? {
            if let reference = callee.as(DeclReferenceExprSyntax.self) {
                return Gate.localBindingScope(reference.baseName) == nil ? reference.baseName.sourceIdentifierName : nil
            }
            guard let member = callee.as(MemberAccessExprSyntax.self),
                  let base = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
                  base == "self" || base == "Self" || base == owner else { return nil }
            return member.declName.baseName.sourceIdentifierName
        }

        func field(_ base: ExprSyntax) -> String? {
            if let field = Gate.explicitField(base) { return field.sourceIdentifierName }
            guard let reference = base.as(DeclReferenceExprSyntax.self),
                  Gate.localBindingScope(reference.baseName) == nil else { return nil }
            return reference.baseName.sourceIdentifierName
        }

        // Match the positions where Gate carries a member action into the
        // parent: a statement or the direct initializer of its returned value.
        // Reads inside expressions, including a mailbox room test, use the getter.
        func child(_ call: FunctionCallExprSyntax) -> String? {
            guard let access = call.calledExpression.as(MemberAccessExprSyntax.self),
                  let base = access.base, access.declName.baseName.text != "isEnabled" else { return nil }
            var parent = call.parent
            if parent?.is(TryExprSyntax.self) == true { parent = parent?.parent }
            guard let parent, parent.is(CodeBlockItemSyntax.self) || parent.is(ExpressionStmtSyntax.self)
                    || parent.is(InitializerClauseSyntax.self) else { return nil }
            if let name = field(base), owned.contains(name) { return name }
            guard let subscripted = base.as(OptionalChainingExprSyntax.self)?.expression.as(SubscriptCallExprSyntax.self),
                  let name = field(subscripted.calledExpression), copies.contains(name) else { return nil }
            return name
        }
    }

    /// Only helpers reachable from an effectful operation by following calls
    /// backwards need an overload. A same-name family shares that decision.
    private struct Plan {
        var roles: Roles
        let lifted: Set<String>
        let reads: Gate.EnabledReads

        init(_ model: some DeclGroupSyntax) {
            let roles = Roles(model)
            self.roles = roles
            reads = Gate.EnabledReads(model)
            var selected = Set<String>()
            var callers: [String: Set<String>] = [:]
            for item in model.memberBlock.members {
                guard let method = item.decl.as(FunctionDeclSyntax.self), eligible(method), let body = method.body else { continue }
                let name = method.name.sourceIdentifierName
                if forced(method) || self.reads.contains(name) { selected.insert(name); continue }
                let reads = Calls(roles)
                reads.walk(body)
                if reads.direct { selected.insert(name) }
                for call in reads.names { callers[call, default: []].insert(name) }
            }
            var pending = Array(selected)
            while let next = pending.popLast() {
                for caller in callers[next] ?? [] where selected.insert(caller).inserted { pending.append(caller) }
            }
            lifted = selected
        }

        func includes(_ method: FunctionDeclSyntax) -> Bool {
            eligible(method) && lifted.contains(method.name.sourceIdentifierName)
        }
    }

    private final class Calls: SyntaxVisitor {
        let roles: Roles
        var direct = false
        var names = Set<String>()

        init(_ roles: Roles) {
            self.roles = roles
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
            if node.macroName.text == "oneOf" || node.macroName.text == "choose" { direct = true }
            return .visitChildren
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let name = roles.localName(node.calledExpression) {
                if name == "assert" || name == "isEnabled" { direct = true }
                names.insert(name)
            }
            if roles.child(node) != nil { direct = true }
            if let base = node.calledExpression.as(MemberAccessExprSyntax.self)?.base, let name = roles.field(base),
               roles.services.contains(name) || roles.linked.contains(name) { direct = true }
            return .visitChildren
        }
    }

    private final class Writer<Context: MacroExpansionContext>: SyntaxRewriter {
        let plan: Plan
        let context: Context
        private var readsService = false
        /// Whether the body picks a member for `first` on a `Set`, which can throw the script's refusal.
        private var picks = false

        init(plan: Plan, context: Context) {
            self.plan = plan
            self.context = context
            super.init(viewMode: .sourceAccurate)
        }

        func implementation(_ method: FunctionDeclSyntax) -> FunctionDeclSyntax {
            var result = method.trimmed
            result.attributes = []
            // Rewrite the original nodes while their assertion locations are still mapped.
            readsService = false
            picks = false
            result.body = method.body.map { visit($0) }
            // Keep the rewritten block attached to its parameters during lexical lookup.
            if let body = result.body { result.body = plan.reads.rewriting(body).cast(CodeBlockSyntax.self) }
            let throwsRefusal = method.signature.effectSpecifiers?.throwsClause.map { clause in
                clause.type.map { ["Refusal", "SwiftTLA.Refusal", "any Error", "Error"].contains($0.trimmedDescription) } ?? true
            } ?? false
            if readsService && method.signature.effectSpecifiers?.throwsClause == nil || picks && !throwsRefusal,
               let body = result.body {
                // A service action has no return value. A nonthrowing one can
                // only be refused by the script, which records the rejection
                // for the enclosing attempt. Stop before using a missing reply.
                result.body = """
                {
                    do throws(SwiftTLA.Refusal) \(body)
                    catch { return }
                }
                """
            }
            var parameters = method.signature.parameterClause.parameters.map {
                $0.with(\.attributes, []).with(\.trailingComma, .commaToken(trailingTrivia: .space))
            }
            parameters.append(FunctionParameterSyntax(firstName: .identifier("_swiftTLAChoices"),
                colon: .colonToken(trailingTrivia: .space), type: TypeSyntax("SwiftTLA.ChoiceScript?"),
                trailingComma: .commaToken(trailingTrivia: .space)))
            parameters.append(FunctionParameterSyntax(firstName: .identifier("_swiftTLAAssertions"),
                colon: .colonToken(trailingTrivia: .space), type: TypeSyntax("SwiftTLA._AuthoredAssertions?")))
            result.signature.parameterClause.parameters = FunctionParameterListSyntax(parameters)
            return result
        }

        /// `first` on a `Set` field names no first member: the check tries each member.
        override func visit(_ node: MemberAccessExprSyntax) -> ExprSyntax {
            guard node.declName.baseName.text == "first", let base = node.base, let name = unorderedField(base) else {
                return super.visit(node)
            }
            picks = true
            let label = StringLiteralExprSyntax(content: "\(base.trimmedDescription).first")
            // Without the gate's answer, Swift's overloads decide: a `Set` picks, any other type gives its own `first`.
            let pick: ExprSyntax = plan.roles.unordered == nil
                ? "(try SwiftTLA._firstOfField(self.\(raw: name), \\.first, \(label), choices: _swiftTLAChoices))"
                : "(try SwiftTLA._anyMember(self.\(raw: name), \(label), choices: _swiftTLAChoices))"
            return pick.with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia)
        }

        private func fieldPicks(_ name: String) -> Bool {
            plan.roles.unordered.map { $0.contains(name) } ?? plan.roles.stored.contains(name)
        }

        private func unorderedField(_ base: ExprSyntax) -> String? {
            if let reference = base.as(DeclReferenceExprSyntax.self), Gate.localBindingScope(reference.baseName) == nil {
                let name = reference.baseName.sourceIdentifierName
                return fieldPicks(name) ? name : nil
            }
            if let member = base.as(MemberAccessExprSyntax.self),
               member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" {
                let name = member.declName.baseName.sourceIdentifierName
                return fieldPicks(name) ? name : nil
            }
            return nil
        }

        override func visit(_ node: MacroExpansionExprSyntax) -> ExprSyntax {
            guard let word = ModelWord(rawValue: node.macroName.text), word != .anyOf else { return super.visit(node) }
            return visit(word.expression(of: node)).with(\.leadingTrivia, node.leadingTrivia)
                .with(\.trailingTrivia, node.trailingTrivia)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
            let rewritten = super.visit(node)
            guard var call = rewritten.as(FunctionCallExprSyntax.self) else { return rewritten }
            if let name = plan.roles.localName(node.calledExpression) {
                if name == "assert", let condition = call.arguments.first?.expression {
                    return assertion(node, condition: condition, message: call.arguments.dropFirst().first?.expression)
                }
                guard name == "isEnabled" || plan.lifted.contains(name) || plan.reads.contains(name) else { return rewritten }
            } else if var access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base {
                if base.trimmedDescription == "SwiftTLA",
                   ["_oneOf", "_choose", "_serviceAnswer", "_serviceAttempt", "_serviceAttemptReturn", "_serviceReturn"]
                    .contains(access.declName.baseName.text) {
                    append("choices", value: "_swiftTLAChoices", to: &call)
                    return ExprSyntax(call)
                }
                if let role = plan.roles.child(node) {
                    access.base = child(base, role: role)
                } else if let original = node.calledExpression.as(MemberAccessExprSyntax.self)?.base,
                          let name = plan.roles.field(original), plan.roles.services.contains(name) {
                    let gateway: ExprSyntax = "self._swiftTLAGateway_\(raw: name)(choices: _swiftTLAChoices)"
                    access.base = gateway.with(\.leadingTrivia, base.leadingTrivia).with(\.trailingTrivia, base.trailingTrivia)
                    readsService = true
                    call.calledExpression = ExprSyntax(access)
                    let attempt: ExprSyntax = "try \(call.trimmed)"
                    return attempt.with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia)
                } else {
                    return rewritten
                }
                call.calledExpression = ExprSyntax(access)
            } else {
                return rewritten
            }
            append("_swiftTLAChoices", value: "_swiftTLAChoices", to: &call)
            append("_swiftTLAAssertions", value: "_swiftTLAAssertions", to: &call)
            return ExprSyntax(call)
        }

        private func child(_ base: ExprSyntax, role: String) -> ExprSyntax {
            let slot: ExprSyntax = "self[_swiftTLAChild_\(raw: role): _swiftTLAChoices, assertions: _swiftTLAAssertions]"
            if var optional = base.as(OptionalChainingExprSyntax.self),
               var indexed = optional.expression.as(SubscriptCallExprSyntax.self) {
                indexed.calledExpression = slot.with(\.leadingTrivia, base.leadingTrivia)
                optional.expression = ExprSyntax(indexed)
                return ExprSyntax(optional)
            }
            return slot.with(\.leadingTrivia, base.leadingTrivia).with(\.trailingTrivia, base.trailingTrivia)
        }

        private func append(_ label: String, value: ExprSyntax, to call: inout FunctionCallExprSyntax) {
            var arguments = Array(call.arguments)
            if !arguments.isEmpty { arguments[arguments.count - 1].trailingComma = .commaToken(trailingTrivia: .space) }
            arguments.append(LabeledExprSyntax(label: .identifier(label), colon: .colonToken(trailingTrivia: .space),
                                               expression: value))
            call.arguments = LabeledExprListSyntax(arguments)
        }

        private func assertion(_ original: FunctionCallExprSyntax, condition: ExprSyntax, message: ExprSyntax?) -> ExprSyntax {
            let site = original.leftParen.flatMap { context.location(of: $0, at: .afterLeadingTrivia, filePathMode: .fileID) }
            let failure: ExprSyntax = """
            if !(\(condition.trimmed)) {
                SwiftTLA._authoredAssertionFailed(\(message?.trimmed ?? "\"\""), owner: Self.self,
                    file: \(site?.file ?? "#fileID"), line: \(site?.line ?? "#line"), column: \(site?.column ?? "#column"),
                    assertions: _swiftTLAAssertions)
            }
            """
            let indent = original.firstToken(viewMode: .sourceAccurate)?.indentationOfLine ?? []
            return failure.indented(by: indent).with(\.leadingTrivia, original.leadingTrivia)
                .with(\.trailingTrivia, original.trailingTrivia)
        }
    }
}
