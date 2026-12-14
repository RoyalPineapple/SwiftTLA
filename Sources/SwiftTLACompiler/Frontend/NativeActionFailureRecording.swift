import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLA

package func nativeOrderedIntAssignmentFailureSource(actionOrdinal: Int, preceding: [String]) -> String {
    "SwiftTLA._recordNativeOrderedIntAssignmentFailure(&context, actionOrdinal: \(actionOrdinal), "
        + "assignmentOrdinal: \(preceding.count + 1), preceding: [\(preceding.joined(separator: ", "))], reason: failure)"
}

private func nativeAlternativeFailureRecordingSource(
    regions: [AlternativeFailureRegion], site: BinderID, action: Int, lexical: [String], program: IRProgram
) -> String? {
    func recording(in region: AlternativeFailureRegion, at position: Int, prefix: String) -> String? {
        guard lexical.count == position else { return nil }
        let before = zip(region.bindings.prefix(position), lexical).compactMap { origin, local -> String? in
            guard let name = program.binderNames[origin.binder], "_\(name)_\(origin.binder.ordinal)" == local else {
                return nil
            }
            let value: String
            switch program.bindingTypes[origin.binder] {
            case .int?: value = ".int(\(local))"
            case .bool?: value = ".bool(\(local))"
            default: return nil
            }
            return "(binding: \(origin.binder.ordinal), target: \(origin.target.ordinal), value: \(value))"
        }
        guard before.count == position else { return nil }
        return prefix + "site: \(site.ordinal), target: \(region.bindings[position].target.ordinal), "
            + "before: [\(before.joined(separator: ", "))], reason: failure)"
    }
    if let region = regions.first(where: { $0.sharedIndex(of: site) != nil }),
       let position = region.sharedIndex(of: site) {
        return recording(in: region, at: position,
            prefix: "SwiftTLA._recordNativeSharedPrefixFailure(&context, action: \(action), ")
    }
    for region in regions {
        guard let position = region.index(of: site) else { continue }
        return recording(in: region, at: position,
            prefix: "SwiftTLA._recordNativeAlternativeFailure(&context, action: \(action), branch: \(region.armOrdinal), ")
    }
    return nil
}

package func nativeActionFailureRecordingSource(
    value: IRExpr, site: BinderID, action: ActionID, lexical: [String],
    regions: [AlternativeFailureRegion], program: IRProgram, projectedPreceding: [String]? = nil
) -> String? {
    let addition = value.operation == .add && value.resultType == .int
    if addition || value.isObservedAlternativeIntegerOperation,
       let branch = nativeAlternativeFailureRecordingSource(regions: regions, site: site,
           action: action.ordinal, lexical: lexical, program: program) {
        return branch
    }
    guard addition, program.requiresOrderedIntOutput(action) || projectedPreceding != nil else { return nil }
    return nativeOrderedIntAssignmentFailureSource(actionOrdinal: action.ordinal, preceding: projectedPreceding ?? lexical)
}
