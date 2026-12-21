import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport

extension Model {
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
            guard let name = TLAName(label), let predicate = module.checks.assertionChecks[name],
                  module.checks.invariants.contains(predicate) else {
                throw EvidenceFormatError.invalidField(record: label, field: "exported assertion invariant")
            }
            for position in 0..<sites.count {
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
