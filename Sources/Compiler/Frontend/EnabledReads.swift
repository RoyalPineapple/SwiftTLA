import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension Gate {
    /// Lexical access to the already checked selectors. Only getters and methods
    /// that can reach isEnabled need to receive a borrowed row at a call site.
    package struct EnabledReads: Sendable {
        private var getters: Set<String> = []
        private var methods: Set<String> = []

        package init() {}

        package init(_ owner: some DeclGroupSyntax) {
            guard owner.memberBlock.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == "isEnabled" }) else { return }
            var callers: [String: Set<String>] = [:]
            var properties = Set<String>()
            for member in owner.memberBlock.members {
                let name: String
                let body: CodeBlockItemListSyntax
                if let method = member.decl.as(FunctionDeclSyntax.self),
                   method.signature.effectSpecifiers?.asyncSpecifier == nil, let statements = method.body?.statements {
                    name = method.name.sourceIdentifierName
                    body = statements
                } else if let binding = member.decl.as(VariableDeclSyntax.self)?.bindings.first,
                          let field = binding.pattern.as(IdentifierPatternSyntax.self),
                          let statements = binding.accessorBlock?.getterBody {
                    name = field.identifier.sourceIdentifierName
                    properties.insert(name)
                    body = statements
                } else { continue }
                let references = References()
                references.walk(body)
                for reference in references.names { callers[reference, default: []].insert(name) }
            }
            var seen = Set<String>()
            var pending = ["isEnabled"]
            while let next = pending.popLast() {
                for name in callers[next] ?? [] where seen.insert(name).inserted { pending.append(name) }
            }
            getters = properties.intersection(seen)
            methods = seen.subtracting(getters)
        }

        package func contains(_ name: String) -> Bool { getters.contains(name) || methods.contains(name) }

        package func expression(_ name: String, on receiver: String, query: String, arguments: String? = nil) -> String {
            let base = receiver + ".`" + name + "`"
            guard contains(name) else { return base + (arguments.map { "(" + $0 + ")" } ?? "") }
            let entry = arguments == nil ? receiver + "._swiftTLARead_" + name : base
            let inputs = arguments.flatMap { $0.isEmpty ? nil : $0 + ", " } ?? ""
            return entry + "(" + inputs + "_swiftTLAChoices: " + query + "._choices, _swiftTLAAssertions: nil)"
        }

        /// Bare names can be shadowed. A qualified read belongs to this model
        /// only on self or another known endpoint of the same move.
        private struct Receiver {
            var endpoint: String?
            var parameters: Set<String> = []

            func contains(_ reference: DeclReferenceExprSyntax) -> Bool {
                guard let member = reference.parent?.as(MemberAccessExprSyntax.self), member.declName.id == reference.id else {
                    return !parameters.contains(reference.baseName.sourceIdentifierName)
                        && Gate.localBindingScope(reference.baseName) == nil
                }
                if endpoint == nil, Gate.previousBase(member.base) { return true }
                guard let base = member.base?.as(DeclReferenceExprSyntax.self) else { return false }
                let name = base.baseName.sourceIdentifierName
                if base.baseName.tokenKind == .keyword(.self) || name == endpoint { return true }
                guard let method = Gate.localBindingScope(base.baseName)?.as(FunctionDeclSyntax.self) else { return false }
                return method.signature.parameterClause.parameters.contains {
                    ($0.secondName ?? $0.firstName).sourceIdentifierName == name && $0.type.trimmedDescription == "Self"
                }
            }

            func calledName(_ call: FunctionCallExprSyntax) -> String? {
                guard let reference = call.calledExpression.as(DeclReferenceExprSyntax.self)
                        ?? call.calledExpression.as(MemberAccessExprSyntax.self)?.declName,
                      contains(reference) else { return nil }
                return reference.baseName.sourceIdentifierName
            }
        }

        private final class References: SyntaxVisitor {
            var names = Set<String>()
            let receiver = Receiver()
            init() { super.init(viewMode: .sourceAccurate) }
            override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
                if receiver.calledName(node) == "isEnabled" { names.insert("isEnabled") }
                return .visitChildren
            }

            override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
                let name = node.baseName.sourceIdentifierName
                if name != "isEnabled", receiver.contains(node) { names.insert(name) }
                return .visitChildren
            }
        }

        package func rewriting(
            _ body: some SyntaxProtocol, query: String? = nil, endpoint: String? = nil, parameters: Set<String> = []
        ) -> Syntax {
            guard !getters.isEmpty || query != nil else { return Syntax(body) }
            let receiver = Receiver(endpoint: endpoint, parameters: parameters)
            return Access(reads: self, query: query, receiver: receiver).rewrite(body)
        }

        /// A getter is a call only when it reads a demanded binding. Keep
        /// conditions and closure bodies in their original Swift scopes.
        private final class Access: SyntaxRewriter {
            let reads: EnabledReads
            let query: String?
            let receiver: Receiver
            init(reads: EnabledReads, query: String?, receiver: Receiver) {
                self.receiver = receiver
                self.reads = reads
                self.query = query
                super.init(viewMode: .sourceAccurate)
            }

            private func call(_ name: String, base: ExprSyntax?, at node: some ExprSyntaxProtocol) -> ExprSyntax {
                let receiver = base?.trimmedDescription ?? "self"
                let choices = query.map { $0 + "._choices" } ?? "_swiftTLAChoices"
                let assertions = query == nil ? "_swiftTLAAssertions" : "nil"
                let result: ExprSyntax = """
                \(raw: receiver)._swiftTLARead_\(raw: name)(_swiftTLAChoices: \(raw: choices), _swiftTLAAssertions: \(raw: assertions))
                """
                return result.with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia)
            }

            override func visit(_ node: DeclReferenceExprSyntax) -> ExprSyntax {
                let name = node.baseName.sourceIdentifierName
                guard reads.getters.contains(name) else { return super.visit(node) }
                if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id { return super.visit(node) }
                guard receiver.contains(node) else { return super.visit(node) }
                return call(name, base: nil, at: node)
            }

            override func visit(_ node: MemberAccessExprSyntax) -> ExprSyntax {
                let name = node.declName.baseName.sourceIdentifierName
                guard reads.getters.contains(name), let base = node.base, receiver.contains(node.declName) else {
                    return super.visit(node)
                }
                return call(name, base: base, at: node)
            }

            override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
                let visited = super.visit(node)
                guard let query, var result = visited.as(FunctionCallExprSyntax.self) else { return visited }
                guard let name = receiver.calledName(node), name == "isEnabled" || reads.methods.contains(name) else { return visited }
                var args = Array(result.arguments)
                if !args.isEmpty { args[args.count - 1].trailingComma = .commaToken(trailingTrivia: .space) }
                let inputs: ExprSyntax = "bind(_swiftTLAChoices: \(raw: query)._choices, _swiftTLAAssertions: nil)"
                args.append(contentsOf: inputs.cast(FunctionCallExprSyntax.self).arguments)
                result.arguments = LabeledExprListSyntax(args)
                return ExprSyntax(result)
            }
        }
    }
}
