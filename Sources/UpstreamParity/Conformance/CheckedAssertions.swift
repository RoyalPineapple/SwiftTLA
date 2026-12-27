import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport

extension CheckedModel {
    /// Native machines name each assert. Export checks the entire step for every choice,
    /// even if no user-defined property was selected. Only expose names with such a check.
    func assertionOperators(in module: ExportedModule) throws -> [String: TLAName] {
        let steps = Set(processes.flatMap(\.steps))
        var ordinal = 0
        var result: [String: TLAName] = [:]
        for (index, action) in actions.enumerated() {
            let sites = Set(action.body.flatMap(\.assertionSites))
            guard !sites.isEmpty else { continue }
            let label = action.name.tla ?? action.name.swift
            let name = module.identifiers.orderedActions[index]
            guard let predicates = module.checks.assertionChecks[name],
                  predicates.count == sites.count, predicates.allSatisfy(module.checks.invariants.contains) else {
                throw EvidenceFormatError.invalidField(record: label, field: "exported assertion invariant")
            }
            for (position, predicate) in predicates.enumerated() {
                let key: String
                if steps.contains(index) {
                    key = CompilerAssertionName.algorithm(ordinal: ordinal)
                    ordinal += 1
                } else {
                    key = CompilerAssertionName.step(label: label, ordinal: position)
                }
                guard result.updateValue(predicate, forKey: key) == nil else {
                    throw EvidenceFormatError.invalidField(record: label, field: "ambiguous assertion invariant")
                }
            }
        }
        return result
    }
}
