import SwiftParser
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA

/// Outlines repeated register-writing guards from one verified transition. The register
/// context stays live in the enclosing function; only evaluated branch values are passed.
final class NativeCheckingGuards {
    private struct Site {
        let definition: Int
        let expression: String
        let arguments: [String]
        let parameters: [String]
    }
    private var sites: [Site] = []

    private let plan: GuardOutlining

    init(_ plan: GuardOutlining) {
        self.plan = plan
    }

    func record(_ predicate: CompiledExpression, source: String, emitter: NativeSwiftEmitter) throws {
        guard let call = plan.calls[predicate] else { return }
        let captures = call.arguments
        let parameters = try captures.map { id in
            guard let type = emitter.program.bindingTypes[id] else { throw emitter.unsupported("untyped guard input") }
            return "_ \(emitter.binder(id)): \(try emitter.swiftType(type))"
        }
        sites.append(Site(definition: call.definition, expression: source, arguments: captures.map(emitter.binder), parameters: parameters))
    }

    func outlining(_ declaration: DeclSyntax) -> DeclSyntax {
        guard sites.count > 1, var method = declaration.as(FunctionDeclSyntax.self), let body = method.body else {
            return declaration
        }
        var emitted: Set<Int> = []
        var helpers: [CodeBlockItemSyntax] = []
        let rewrite = Calls()
        for site in sites {
            let name = "_checkingGuard\(site.definition)"
            if emitted.insert(site.definition).inserted {
                let source = """
                func \(name)(\(site.parameters.joined(separator: ", "))) throws -> \(nativeBoolType) {
                    return \(site.expression)
                }
                """
                var parser = Parser(source, maximumNestingLevel: 256)
                let helper = DeclSyntax.parse(from: &parser)
                guard !helper.hasError else { return declaration }
                helpers.append(CodeBlockItemSyntax(item: .decl(helper), trailingTrivia: .newline))
            }
            var parser = Parser(site.expression, maximumNestingLevel: 256)
            let original = ExprSyntax.parse(from: &parser)
            guard !original.hasError else { return declaration }
            let key = Calls.tokens(original)
            let call = "try \(name)(\(site.arguments.joined(separator: ", ")))"
            if let prior = rewrite.calls[key], prior != call { return declaration }
            rewrite.calls[key] = call
            rewrite.remaining[key, default: 0] += 1
        }
        guard !helpers.isEmpty, var result = rewrite.rewrite(body).as(CodeBlockSyntax.self),
              rewrite.remaining.values.allSatisfy({ $0 == 0 }) else { return declaration }
        // A helper reads projected state through the visitor's lazy locals, so it follows their declarations.
        let statements = Array(result.statements)
        let projections = statements.prefix { item in
            if let function = item.item.as(FunctionDeclSyntax.self) {
                return function.name.text.hasPrefix(nativeStateProjectionPrefix)
            }
            return item.item.as(VariableDeclSyntax.self)?.bindings.first?.pattern
                .as(IdentifierPatternSyntax.self)?.identifier.text.hasPrefix(nativeStateProjectionPrefix) == true
        }.count
        result.statements = CodeBlockItemListSyntax(Array(statements.prefix(projections)) + helpers + Array(statements.dropFirst(projections)))
        method.body = result
        return DeclSyntax(method)
    }

    private final class Calls: SyntaxRewriter {
        typealias Tokens = [[UInt8]]
        var calls: [Tokens: String] = [:]
        var remaining: [Tokens: Int] = [:]

        static func tokens(_ expression: ExprSyntax) -> Tokens {
            expression.tokens(viewMode: .sourceAccurate).map { Array($0.text.utf8) }
        }

        override func visit(_ node: GuardStmtSyntax) -> StmtSyntax {
            guard node.conditions.count == 1, var condition = node.conditions.first,
                  case .expression(let original) = condition.condition else { return super.visit(node) }
            let key = Self.tokens(original)
            guard let call = calls[key] else { return super.visit(node) }
            remaining[key, default: 0] -= 1
            condition.condition = .expression(ExprSyntax(stringLiteral: call).with(\.trailingTrivia, original.trailingTrivia))
            return StmtSyntax(node.with(\.conditions, ConditionElementListSyntax([condition])))
        }
    }
}
