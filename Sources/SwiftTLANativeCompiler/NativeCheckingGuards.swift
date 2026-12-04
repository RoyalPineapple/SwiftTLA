import SwiftParser
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA

/// Outlines repeated register-writing guards from one verified transition. The register
/// context stays live in the enclosing function; only evaluated branch values are passed.
final class NativeCheckingGuards {
    private enum Operand: Hashable {
        case exact(CompiledOperation), reference(Int)
        case recordField([UInt8]), recordFields([[UInt8]])
        case read(Int, CompiledValueType), exists(Int), forAll(Int), filter(Int), map(Int)
        case select(Int), function(Int), binding(Int)
    }
    private struct Node: Hashable {
        let operation: Operand
        let type: CompiledValueType
        let arity: Int
    }
    private struct Site {
        let key: [Node]
        let expression: String
        let arguments: [String]
        let parameters: [String]
    }
    private var sites: [Site] = []

    func record(_ predicate: CompiledExpression, source: String, scope: [BinderID],
                emitter: NativeSwiftEmitter) throws {
        var pending = [predicate]
        var key: [Node] = []
        var positions: [CompiledExpression: Int] = [:]
        var aliases: [BinderID: Int] = [:]
        var captures: [BinderID] = []
        let incoming = Set(scope)
        var writesRegister = false
        func alias(_ id: BinderID) -> Int {
            if let prior = aliases[id] { return prior }
            let local = aliases.count
            aliases[id] = local
            if incoming.contains(id) { captures.append(id) }
            return local
        }
        while let node = pending.popLast() {
            if let position = positions[node] {
                key.append(Node(operation: .reference(position), type: node.resultType, arity: 0))
                continue
            }
            positions[node] = key.count
            let operation: Operand
            switch node.operation {
            case .recordAccess(let field): operation = .recordField(Array(field.utf8))
            case .recordLiteral(let fields): operation = .recordFields(fields.map { Array($0.utf8) })
            case .setCheckingRegister:
                writesRegister = true
                operation = .exact(node.operation)
            case .boundValue(let id) where incoming.contains(id) || aliases[id] != nil:
                let type = emitter.program.bindingTypes[id] ?? node.resultType
                operation = .read(alias(id), type)
            case .exists(let id): operation = .exists(alias(id))
            case .forAll(let id): operation = .forAll(alias(id))
            case .setFilter(let id): operation = .filter(alias(id))
            case .setMap(let id): operation = .map(alias(id))
            case .sequenceSelect(let id): operation = .select(alias(id))
            case .functionLiteral(let id): operation = .function(alias(id))
            case .letValue(let id): operation = .binding(alias(id))
            // Calls can read an enclosing lexical environment absent from their operand list.
            case .enabledAction, .call, .checkedCall, .operatorReference, .operatorApplication, .letIn,
                 .choose, .foldFunction: return
            default: operation = .exact(node.operation)
            }
            key.append(Node(operation: operation, type: node.resultType, arity: node.children.count))
            pending.append(contentsOf: node.children.reversed())
        }
        guard writesRegister else { return }
        let parameters = try captures.map { id in
            guard let type = emitter.program.bindingTypes[id] else { throw emitter.unsupported("untyped guard input") }
            return "_ \(emitter.binder(id)): \(try emitter.swiftType(type))"
        }
        sites.append(Site(key: key, expression: source, arguments: captures.map(emitter.binder), parameters: parameters))
    }

    func outlining(_ declaration: DeclSyntax) -> DeclSyntax {
        guard sites.count > 1, var method = declaration.as(FunctionDeclSyntax.self), let body = method.body else {
            return declaration
        }
        let counts = Dictionary(grouping: sites, by: \.key).mapValues(\.count)
        var names: [[Node]: String] = [:]
        var helpers: [CodeBlockItemSyntax] = []
        let rewrite = Calls()
        for site in sites where counts[site.key, default: 0] > 1 {
            let name: String
            if let existing = names[site.key] { name = existing }
            else {
                name = "_checkingGuard\(helpers.count)"
                names[site.key] = name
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
        result.statements = CodeBlockItemListSyntax(helpers + Array(result.statements))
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
