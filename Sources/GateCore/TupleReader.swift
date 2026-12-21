import SwiftSyntax
import SwiftTLACheckedModel

/// The fixed-arity values in SwiftTLA/Values/TypedValues.swift.
enum TupleType: String {
    case pair = "Pair", triple = "Triple", quadruple = "Quadruple", quintuple = "Quintuple"

    private var labels: [String] {
        let count = switch self {
        case .pair: 2
        case .triple: 3
        case .quadruple: 4
        case .quintuple: 5
        }
        return Array(["first", "second", "third", "fourth", "fifth"].prefix(count))
    }

    func read(
        _ clause: GenericArgumentClauseSyntax?, using reader: TypeReader, at node: some SyntaxProtocol
    ) throws(Refusal) -> ModelType.Record {
        guard let arguments = clause?.arguments, arguments.count == labels.count else {
            throw reader.expressions.refuse(node, "Give `\(rawValue)` exactly \(labels.count) element types.")
        }
        var fields: [ModelType.Record.Field] = []
        for (name, argument) in zip(labels, arguments) {
            guard case .type(let type) = argument.argument else { throw reader.expressions.refuse(argument, "Give an element type.") }
            fields.append(.init(name: name, type: try reader.read(type)))
        }
        return .init(tuple: rawValue, fields: fields)
    }

    func inferred(_ values: [Expr]) -> ModelType.Record {
        .init(tuple: rawValue, fields: zip(labels, values).map { .init(name: $0, type: $1.type) })
    }

    func matches(_ arguments: LabeledExprListSyntax) -> Bool { arguments.map { $0.label?.text } == labels }
}

extension ExprReader {
    func tupleCall(_ call: FunctionCallExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr? {
        let generic = call.calledExpression.as(GenericSpecializationExprSyntax.self)
        let callee = generic?.expression ?? call.calledExpression
        let name: String
        if let qualified = callee.as(MemberAccessExprSyntax.self), qualified.base?.trimmedDescription == "SwiftTLA" {
            name = qualified.declName.baseName.text
        } else if let bare = callee.as(DeclReferenceExprSyntax.self), scope.functions(bare.baseName.text).isEmpty {
            name = bare.baseName.text
        } else { return nil }

        let shape: TupleType, declared: ModelType.Record?
        if case .record(let alias) = aliases[name], alias.isTuple, let tuple = TupleType(rawValue: alias.name), generic == nil {
            shape = tuple
            declared = alias
        } else if let tuple = TupleType(rawValue: name) {
            shape = tuple
            if let generic {
                declared = try tuple.read(generic.genericArgumentClause, using: TypeReader(expressions: self), at: generic)
            } else if case .record(let wanted) = expecting, wanted.name == name, wanted.isTuple {
                declared = wanted
            } else { declared = nil }
        } else { return nil }
        guard call.trailingClosure == nil, shape.matches(call.arguments) else {
            throw refuse(call, "Give each element of `\(name)` in order, starting with `first:` and `second:`.")
        }
        var values: [Expr] = []
        for (index, argument) in call.arguments.enumerated() {
            let expected = declared?.fields[index].type
            let value = try read(argument.expression, &scope, expecting: expected)
            if let expected, value.type != expected { throw refuse(argument, "This is \(value.type), not \(expected).") }
            values.append(value)
        }
        let record = declared ?? shape.inferred(values)
        return try malformed(call) { () throws(Expr.Malformed) in try .record(record, values, at: span(call)) }
    }
}
