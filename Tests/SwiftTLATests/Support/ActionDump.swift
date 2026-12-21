@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A small text of one compiled action, for comparison with a hand-written expectation.
///
/// Parameters are `p1…` and other binders `b1…`, numbered by first declaration. An indented line is inside the scope
/// of the binder above it. Fields use their declared names. The write number counts the writes on the line's own path.
/// Compiler ordinals, source offsets and binder names never appear. A literal TRUE guard imposes nothing and is omitted.
func actionDump(_ action: CompiledAction, layout: DeclTable) -> String {
    actionDump(name: action.declaration.name, bindings: action.bindings, body: action.body, layout: layout)
}

func actionDump(name: String, bindings: [CompiledActionBinding], body: IRAction, layout: DeclTable) -> String {
    var dumper = ActionDumper(layout: layout)
    dumper.lines = ["action \(name)"]
    var scope = ActionDumper.Scope()
    for (index, binding) in bindings.enumerated() {
        let local = "p\(index + 1)"
        dumper.write("parameter \(local) in \(dumper.text(binding.domain, scope))", scope)
        scope = dumper.declaring(binding.binder, as: local, in: scope)
    }
    dumper.append(body, scope)
    return dumper.lines.joined(separator: "\n")
}

private struct ActionDumper {
    struct Scope {
        var visible: [BinderID: String] = [:]
        var depth = 1
        var writes = 0
    }

    let layout: DeclTable
    var lines: [String] = []
    private var binderCount = 0
    private var declared: [BinderID: String] = [:]

    init(layout: DeclTable) { self.layout = layout }

    mutating func write(_ line: String, _ scope: Scope) {
        lines.append(String(repeating: "  ", count: scope.depth) + line)
    }

    mutating func declaring(_ binder: BinderID, as local: String, in scope: Scope) -> Scope {
        declared[binder] = local
        var nested = scope
        nested.visible[binder] = local
        nested.depth += 1
        return nested
    }

    mutating func append(_ action: IRAction, _ scope: Scope) {
        switch action {
        case .assign(let target, let value): write("commit \(field(target)) = \(text(value, scope))", scope)
        case .authoredTurn(let turn): write("turn \(turn.method)", scope)
        case .unchanged(let target): write("keep \(field(target))", scope)
        case .guard_(let condition):
            if condition.booleanConstant != true { write("guard \(text(condition, scope))", scope) }
        case .and(let left, let right):
            append(left, scope)
            append(right, scope)
        case .or(let left, let right):
            alternative("either", left, scope)
            alternative("or", right, scope)
        case .ifElse(let condition, let yes, let no):
            alternative("if \(text(condition, scope))", yes, scope)
            alternative("else", no, scope)
        case .existsAction(let binder, let domain, let body):
            let source = text(domain, scope)
            let local = nextName()
            write("with \(local) in \(source)", scope)
            append(body, declaring(binder, as: local, in: scope))
        case .define(let definition, let value, let body):
            let source = text(value, scope)
            let local = nextName()
            var inner = scope
            if let target = definition.target {
                inner.writes += 1
                let arm = definition.failureArm.map { "arm \($0)" } ?? "shared prefix"
                write("write \(inner.writes) \(local) -> \(field(target)), \(arm) = \(source)", scope)
            } else {
                write("let \(local) = \(source)", scope)
            }
            append(body, declaring(definition.binder, as: local, in: inner))
        }
    }

    private mutating func alternative(_ heading: String, _ body: IRAction, _ scope: Scope) {
        write(heading, scope)
        var nested = scope
        nested.depth += 1
        append(body, nested)
    }

    private mutating func nextName() -> String {
        binderCount += 1
        return "b\(binderCount)"
    }

    private func field(_ id: VariableID) -> String {
        layout.variables.first { $0.id == id }?.declaration.name ?? "undeclared field"
    }

    /// Operands appear in structural order. An operator's own binder is not given a local name, so a read of it
    /// prints as unbound instead of borrowing a name from the action.
    func text(_ expression: IRExpr, _ scope: Scope) -> String {
        switch expression.operation {
        case .stateVariable(let id): return "state.\(field(id))"
        case .boundValue(let id):
            return scope.visible[id] ?? declared[id].map { "out-of-scope \($0)" } ?? "unbound"
        case .value(let value): return literal(value)
        default:
            var operands: [String] = []
            expression.forEachStructuralOperand { _, operand in operands.append(text(operand, scope)) }
            return "\(name(expression.operation))(\(operands.joined(separator: ", ")))"
        }
    }

    private func name(_ operation: CompiledOperation) -> String {
        switch operation {
        case .tupleAccess(let index): "tupleAccess[\(index)]"
        case .recordAccess(let field): "recordAccess[\(field)]"
        case .recordLiteral(let fields): "recordLiteral[\(fields.joined(separator: " "))]"
        default: operation.diagnosticName
        }
    }

    private func literal(_ value: CompiledValue) -> String {
        switch value {
        case .integer(let number): "\(number)"
        case .boolean(let flag): "\(flag)"
        case .string(let string): "\"\(string)\""
        case .constant(let name): "constant \(name)"
        case .set(let members): "{\(members.sorted().map(literal).joined(separator: ", "))}"
        case .tuple(let members): "<<\(members.map(literal).joined(separator: ", "))>>"
        case .controlLocation, .record, .function: "unprinted literal"
        }
    }
}
