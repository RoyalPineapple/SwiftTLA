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

        private final class References: SyntaxVisitor {
            var names = Set<String>()
            init() { super.init(viewMode: .sourceAccurate) }
            override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
                let name = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName
                    ?? node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
                if name?.sourceIdentifierName == "isEnabled" { names.insert("isEnabled") }
                return .visitChildren
            }

            override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
                if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id,
                   member.base == nil { return .skipChildren }
                guard node.baseName.sourceIdentifierName != "isEnabled" else { return .skipChildren }
                names.insert(node.baseName.sourceIdentifierName)
                return .visitChildren
            }
        }

        package func rewriting(_ body: some SyntaxProtocol, query: String? = nil) -> Syntax {
            guard !getters.isEmpty || query != nil else { return Syntax(body) }
            return Access(reads: self, query: query).rewrite(body)
        }

        /// A getter is a call only when it reads a demanded binding. Keep
        /// conditions and closure bodies in their original Swift scopes.
        private final class Access: SyntaxRewriter {
            let reads: EnabledReads
            let query: String?
            init(reads: EnabledReads, query: String?) {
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
                return call(name, base: nil, at: node)
            }

            override func visit(_ node: MemberAccessExprSyntax) -> ExprSyntax {
                let name = node.declName.baseName.sourceIdentifierName
                guard reads.getters.contains(name), let base = node.base else { return super.visit(node) }
                return call(name, base: base, at: node)
            }

            override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
                let visited = super.visit(node)
                guard let query, var result = visited.as(FunctionCallExprSyntax.self) else { return visited }
                let token = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName
                    ?? node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
                guard let name = token?.sourceIdentifierName, name == "isEnabled" || reads.methods.contains(name) else { return visited }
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
