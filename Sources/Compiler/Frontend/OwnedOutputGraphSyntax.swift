import SwiftSyntax

/// What a model's methods say and call, as `SwiftTLA.OwnedOutputGraph` reads it when a model holding `@Owned` members
/// is checked or run: for each `@Action`, the outputs it says (`outputs.name(...)`) and the owned members' actions it
/// calls, also through the model's own methods; for each case of each `@Outputs` method of an owned member, the same.
/// The graph finds owned members whose outputs answer each other without end, output by output: a request and its
/// answer, which end, are not a loop.
package enum OwnedOutputGraphSyntax {
    /// The `static let _swiftTLAOutputGraph` of `declaration`. `line` gives the file and line of a handler's case.
    package static func declaration(
        of declaration: StructDeclSyntax, line: (Syntax) -> (file: String, line: Int)?
    ) -> String {
        let system = WiredSystemSyntax.recognizes(declaration) ? try? WiredSystemSyntax.read(declaration) : nil
        let owned = Dictionary((system?.members ?? []).filter { !$0.isLinked }.map { ($0.handle, $0.typeName) },
                               uniquingKeysWith: { first, _ in first })
        let functions = declaration.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        var bodies: [String: [Syntax]] = [:]
        for function in functions {
            guard let body = function.body else { continue }
            bodies[function.name.text, default: []].append(Syntax(body))
        }
        let helpers = Set(bodies.keys)
        func reach(of nodes: [Syntax]) -> Reach {
            var result = Reach()
            var seen: Set<String> = []
            var pending = nodes
            while let node = pending.popLast() {
                let found = Walker(owned: Set(owned.keys), helpers: helpers)
                found.walk(node)
                result.emits.formUnion(found.emits)
                result.calls.formUnion(found.calls)
                for helper in found.helperCalls where seen.insert(helper).inserted {
                    pending += bodies[helper] ?? []
                }
            }
            return result
        }
        let actions = functions.filter { StructModelSyntax.attribute(named: "Action", in: $0.attributes) != nil }
            .map { "\(String(reflecting: $0.name.text)): \(reach(of: $0.body.map { [Syntax($0)] } ?? []).source)" }
        let handlers = (system?.handlers ?? []).filter { owned[$0.memberHandle] != nil }.map { handler in
            let written = arms(of: handler.declaration).map { arm in
                let place = line(arm.site)
                let cases = arm.cases.map { "[" + $0.sorted().map { String(reflecting: $0) }.joined(separator: ", ") + "]" }
                    ?? "nil"
                return ".init(cases: \(cases), reach: \(reach(of: arm.body).source), "
                    + "file: \(String(reflecting: place?.file ?? "")), line: \(place?.line ?? 0))"
            }
            return ".init(member: \(String(reflecting: handler.memberHandle)), method: \(String(reflecting: handler.method)), "
                + "arms: [\(written.joined(separator: ", "))])"
        }
        var emitted: Set<String> = []
        for function in functions {
            guard let body = function.body else { continue }
            let found = Walker(owned: [], helpers: [])
            found.walk(body)
            emitted.formUnion(found.emits)
        }
        let members = owned.sorted { $0.key < $1.key }
            .map { "\(String(reflecting: $0.key)): { \($0.value)._swiftTLAOutputGraph }" }
        return """
        /// What the model's actions and output methods say and call: a model holding this one finds owned members whose
        /// outputs answer each other without end.
        static var _swiftTLAOutputGraph: SwiftTLA.OwnedOutputGraph {
            SwiftTLA.OwnedOutputGraph(
                model: \(String(reflecting: declaration.name.text)),
                outputs: [\(emitted.sorted().map { String(reflecting: $0) }.joined(separator: ", "))],
                actions: [\(actions.isEmpty ? ":" : actions.joined(separator: ", "))],
                handlers: [\(handlers.joined(separator: ", "))],
                members: [\(members.isEmpty ? ":" : members.joined(separator: ", "))]
            )
        }
        """
    }

    struct Reach {
        var emits: Set<String> = []
        var calls: Set<[String]> = []

        var source: String {
            let calls = self.calls.sorted { $0.joined(separator: ".") < $1.joined(separator: ".") }
                .map { ".init(member: \(String(reflecting: $0[0])), action: \(String(reflecting: $0[1])))" }
            return ".init(emits: [\(emits.sorted().map { String(reflecting: $0) }.joined(separator: ", "))], "
                + "calls: [\(calls.joined(separator: ", "))])"
        }
    }

    struct Arm {
        /// The outputs the case names; nil for `default:` or a method that is not one `switch` over its output.
        let cases: Set<String>?
        let body: [Syntax]
        let site: Syntax
    }

    /// The cases of `handler`'s one `switch` over its output. A method of another shape is one arm for every output.
    static func arms(of handler: FunctionDeclSyntax) -> [Arm] {
        guard let body = handler.body else { return [] }
        let whole = [Arm(cases: nil, body: [Syntax(body)], site: Syntax(handler.name))]
        guard let parameter = handler.signature.parameterClause.parameters.first,
              body.statements.count == 1,
              let switched = body.statements.first?.item.as(ExpressionStmtSyntax.self)?.expression.as(SwitchExprSyntax.self)
                ?? body.statements.first?.item.as(SwitchExprSyntax.self),
              switched.subject.as(DeclReferenceExprSyntax.self)?.baseName.text
                == (parameter.secondName ?? parameter.firstName).text else { return whole }
        var arms: [Arm] = []
        for element in switched.cases {
            guard let switchCase = element.as(SwitchCaseSyntax.self) else { return whole }
            let statements = switchCase.statements.map { Syntax($0) }
            switch switchCase.label {
            case .default:
                arms.append(Arm(cases: nil, body: statements, site: Syntax(switchCase.label)))
            case .case(let label):
                var names: Set<String> = []
                for item in label.caseItems {
                    guard let name = caseName(item.pattern) else { return whole }
                    names.insert(name)
                }
                arms.append(Arm(cases: names, body: statements, site: Syntax(switchCase.label)))
            }
        }
        return arms
    }

    /// The output a case pattern names: `.name`, `.name(...)`, `let .name(...)`, `.name(let x)`.
    private static func caseName(_ pattern: PatternSyntax) -> String? {
        var expression: ExprSyntax
        if let value = pattern.as(ValueBindingPatternSyntax.self) {
            return caseName(value.pattern)
        } else if let value = pattern.as(ExpressionPatternSyntax.self) {
            expression = value.expression
        } else {
            return nil
        }
        if let call = expression.as(FunctionCallExprSyntax.self) { expression = call.calledExpression }
        guard let member = expression.as(MemberAccessExprSyntax.self), member.base == nil else { return nil }
        return member.declName.baseName.text
    }

    /// The outputs said, the owned members' actions called and the own methods called in one body.
    private final class Walker: SyntaxVisitor {
        let owned: Set<String>
        let helpers: Set<String>
        var emits: Set<String> = []
        var calls: Set<[String]> = []
        var helperCalls: Set<String> = []

        init(owned: Set<String>, helpers: Set<String>) {
            self.owned = owned
            self.helpers = helpers
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let access = node.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base {
                let name = access.declName.baseName.text
                let root = Self.selfStripped(base)
                if root == "outputs" {
                    emits.insert(name)
                } else if let root, owned.contains(root) {
                    calls.insert([root, name])
                } else if base.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self),
                          helpers.contains(name) {
                    helperCalls.insert(name)
                }
            } else if let reference = node.calledExpression.as(DeclReferenceExprSyntax.self),
                      helpers.contains(reference.baseName.text) {
                helperCalls.insert(reference.baseName.text)
            }
            return .visitChildren
        }

        /// `name` for `name` and `self.name`.
        private static func selfStripped(_ expression: ExprSyntax) -> String? {
            if let reference = expression.as(DeclReferenceExprSyntax.self) { return reference.baseName.text }
            if let access = expression.as(MemberAccessExprSyntax.self),
               access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                return access.declName.baseName.text
            }
            return nil
        }
    }
}
