import Foundation
import SwiftTLA
import TLAPlusSyntax

extension CompiledOperation {
    var tlaApplicationName: String? {
        switch self {
        case .tupleAppend: "Append"
        case .randomSubset: "RandomSubset"
        case .randomElement: "RandomElement"
        case .setSum: "SumFunctionOnSet"
        case .printReturning: "Print"
        case .printT: "PrintT"
        case .cardinality: "Cardinality"
        case .sequenceSet: "Seq"
        case .tupleLength: "Len"
        case .tupleHead: "Head"
        case .tupleTail: "Tail"
        case .sequenceFromSet: "SeqFromSet"
        default: nil
        }
    }

    /// Current SANY rejects a bare `SUBSET s` or `UNION s` as an operand of `\cup` or `\`.
    var groupsPrefixSetOperands: Bool {
        self == .union || self == .setDifference
    }

    var constructsExpression: Bool {
        switch self {
        case .and, .or, .ifThenElse, .nextState, .stutteringStep, .tupleLiteral, .letValue, .tupleDynamicAccess,
             .functionApply, .functionSet, .functionLiteral, .recordLiteral, .variantLiteral, .recordAccess, .except,
             .tupleReplacing, .tupleSwapping, .tupleAccess, .tupleRemoving, .tuplePrefix, .sequenceSelect,
             .setFilter, .setMap, .forAll, .exists, .choose,
             .negate, .not, .powerSet, .domain, .unionAll:
            true
        default:
            tlaInfixOperator != nil || tlaApplicationName != nil
        }
    }
}

extension TLAExpressionSource {
    /// A prefix `SUBSET` or `UNION` application.
    var isPrefixSetOperation: Bool {
        guard let prefix = expression?.as(PrefixOperatorExprSyntax.self) else { return false }
        return prefix.operator.text == "SUBSET" || prefix.operator.text == "UNION"
    }
}
