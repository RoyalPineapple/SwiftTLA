import SwiftSyntax
import SwiftTLACheckedModel

extension TypeReader {
    func oneOf(_ clause: GenericArgumentClauseSyntax?, at node: some SyntaxProtocol) throws(Refusal) -> ModelType {
        guard let args = clause?.arguments, args.count == 2,
            case .type(let first)? = args.first?.argument, case .type(let second)? = args.last?.argument
        else { throw expressions.refuse(node, "Write `OneOf<First, Second>` with both types.") }
        let union = ModelType.enumeration(.init(unionOf: try read(first), and: try read(second)))
        var records: [ModelType.Record] = []
        var sentinels: Set<String> = []
        for shape in union.alternatives {
            switch shape {
            case .record(let record) where !record.isTuple:
                guard records.allSatisfy({ Self.disjoint(record, $0) }) else {
                    throw expressions.refuse(node, "Two records in this `OneOf` can have the same formal value.")
                }
                records.append(record)
            case .enumeration(let family) where !family.tagged && family.cases.allSatisfy(\.isModelValue):
                for item in family.cases {
                    guard sentinels.insert(item.text).inserted else {
                        throw expressions.refuse(node, "Each model value in `OneOf` needs a distinct name.")
                    }
                }
            default:
                throw expressions.refuse(node, .checked(.unionAlternatives, "Use records and plain enum cases as the alternatives of `OneOf`."))
            }
        }
        guard !records.isEmpty else { throw expressions.refuse(node, .checked(.unionAlternatives, "Give `OneOf` at least one record alternative.")) }
        return union
    }

    /// Two records with the same keys are disjoint if one shared key requires incompatible primitive values.
    private static func disjoint(_ left: ModelType.Record, _ right: ModelType.Record) -> Bool {
        let keys = Set(left.fields.map(\.name))
        if keys != Set(right.fields.map(\.name)) { return true }
        let primitives: Set<ModelType> = [.int, .string, .bool]
        return left.fields.contains { field in
            guard let other = right.fields.first(where: { $0.name == field.name }) else { return false }
            return primitives.contains(field.type) && primitives.contains(other.type) && field.type != other.type
        }
    }
}

extension ExprReader {
    func initialChoices(_ node: ExprSyntax, _ scope: inout Scope, element: ModelType?) throws(Refusal) -> Expr {
        var reader = self
        reader.readsInitialChoices = true
        let choices: Expr
        if let access = node.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "all",
            access.declName.argumentNames == nil, let owner = access.base?.as(DeclReferenceExprSyntax.self),
            owner.baseName.text == "Int", scope.reference("Int", at: span(node)) == nil,
            modelName != "Int", enums["Int"] == nil, records["Int"] == nil, aliases["Int"] == nil {
            throw refuse(node, "`Int` has no finite set of values to choose from. Choose from a range, such as `#anyOf(0...3)`.")
        } else if let arrays = try reader.unboundedArrays(node, &scope, initial: true, element: element) {
            choices = arrays
        } else {
            choices = try reader.read(node, &scope, expecting: element.map(ModelType.set))
        }
        if choices.type.hasMixedRecordDomain {
            guard case .setLiteral = choices.kind else { throw refuse(node, "Write these initial choices as a literal set.") }
        }
        return choices
    }
}

extension Expr {
    var isLiteralAlternative: Bool {
        switch kind {
        case .enumCase(_, let payload):
            if case .enumeration(let family) = type, family.isUnion { !payload[0].type.hasMixedRecordDomain } else { false }
        case .arrayLiteral, .setLiteral:
            if case .enumeration(let family) = type.element { family.isUnion } else { false }
        default: false
        }
    }
}
