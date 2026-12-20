import SwiftSyntax
import SwiftTLAOutputGraph

/// Reads what a model's methods say and call, for `OwnedOutputGraph`: for each `@Action`, the outputs it says
/// (`outputs.name(...)`) and the owned members' actions it calls, also through the model's own methods; for each case
/// of each `@Outputs` method of an owned member, the same. The one reader of this: `@TLAModel` writes its result as the
/// model's `_swiftTLAOutputGraph`, and the gate builds the graph from it for the whole module.
public enum OutputGraphReader {
    /// A model's graph before its owned members' graphs are joined to it.
    public struct Reading: Sendable {
        public let model: String
        public let outputs: [String]
        /// Each `@Action`, in the order written.
        public let actions: [(name: String, reach: OwnedOutputGraph.Reach)]
        public let handlers: [OwnedOutputGraph.Handler]
        /// The type of each owned member, by property.
        public let memberTypes: [String: String]

        /// The graph, with each owned member's graph from `members`, by property.
        public func graph(members: [String: @Sendable () -> OwnedOutputGraph]) -> OwnedOutputGraph {
            OwnedOutputGraph(model: model, outputs: outputs, actions: Dictionary(actions, uniquingKeysWith: { first, _ in first }),
                             handlers: handlers, members: members)
        }
    }

    /// The reading of `declaration`. `owned` gives each `@Owned` member's type by property; `handlers` gives the
    /// `@Outputs(of:)` method of each owned member; `isAction` tells an `@Action` method, as the caller spells the mark;
    /// `line` gives the file and line of a handler's case.
    public static func read(
        _ declaration: StructDeclSyntax, owned: [String: String], handlers: [(member: String, method: FunctionDeclSyntax)],
        isAction: (FunctionDeclSyntax) -> Bool, line: (Syntax) -> (file: String, line: Int)?
    ) -> Reading {
        let functions = declaration.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        var bodies: [String: [Syntax]] = [:]
        for function in functions {
            guard let body = function.body else { continue }
            bodies[function.name.text, default: []].append(Syntax(body))
        }
        let helpers = Set(bodies.keys)
        func reach(of nodes: [Syntax]) -> OwnedOutputGraph.Reach {
            var emits: Set<String> = []
            var calls: Set<[String]> = []
            var seen: Set<String> = []
            var pending = nodes
            while let node = pending.popLast() {
                let found = Walker(owned: Set(owned.keys), helpers: helpers)
                found.walk(node)
                emits.formUnion(found.emits)
                calls.formUnion(found.calls)
                for helper in found.helperCalls where seen.insert(helper).inserted {
                    pending += bodies[helper] ?? []
                }
            }
            return .init(emits: emits.sorted(),
                         calls: calls.sorted { $0.joined(separator: ".") < $1.joined(separator: ".") }
                             .map { .init(member: $0[0], action: $0[1]) })
        }
        let actions = functions.filter(isAction).map { ($0.name.text, reach(of: $0.body.map { [Syntax($0)] } ?? [])) }
        let taken = handlers.filter { owned[$0.member] != nil }.map { handler in
            OwnedOutputGraph.Handler(member: handler.member, method: handler.method.name.text, arms: arms(of: handler.method).map { arm in
                let place = line(arm.site)
                return .init(cases: arm.cases?.sorted(), reach: reach(of: arm.body), file: place?.file ?? "", line: place?.line ?? 0)
            })
        }
        var emitted: Set<String> = []
        for function in functions {
            guard let body = function.body else { continue }
            let found = Walker(owned: [], helpers: [])
            found.walk(body)
            emitted.formUnion(found.emits)
        }
        return Reading(model: declaration.name.text, outputs: emitted.sorted(), actions: actions, handlers: taken,
                       memberTypes: owned)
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
    static func caseName(_ pattern: PatternSyntax) -> String? {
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
