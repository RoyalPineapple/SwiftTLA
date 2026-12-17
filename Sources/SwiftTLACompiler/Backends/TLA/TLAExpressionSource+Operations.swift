import Foundation
import SwiftTLA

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
