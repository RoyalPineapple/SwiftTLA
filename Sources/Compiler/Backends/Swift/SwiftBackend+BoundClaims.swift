import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension SwiftBackend {
    /// The receiver's SystemMember lifts its entire claim table. A payload-only
    /// member has no machine, so its typed getter belongs to the holder instead.
    package static func boundClaims(_ binding: Gate.Result.Binding) throws -> String {
        let owner = binding.owner
        guard let header = owner.header, let model = owner.resolvedOwner ?? owner.model else {
            throw SourceParseDiagnostic(message: "Resolve this holder's claims before emitting its specification.",
                source: binding.declaration)
        }
        let receiver = try binding.receivers.isEmpty ? nil : binding.boundReceiver.handle
        guard header.refinements.isEmpty,
              header.checks.values.allSatisfy({ $0.role == .invariant && !$0.readsPrevious }) else {
            throw SourceParseDiagnostic(message: "This imported holder supports only authored state invariants.",
                source: binding.declaration)
        }

        var rows: [String] = []
        for claim in model.claimDependencies {
            func unsupported() -> SourceParseDiagnostic {
                SourceParseDiagnostic(message: "Bind a directly readable state invariant for '\(claim.name.swift)'.",
                    source: binding.declaration.name)
            }
            let spelling = claim.name.unescapedSwift
            let property: String, getter: String
            switch claim.origin {
            case .authored:
                guard let member = owner.claimIndices.first(where: { $0.value == claim.index })?.key,
                      let declaration = header.checks[member], declaration.name == claim.name else { throw unsupported() }
                property = ".`\(spelling)`"
                getter = "$0._swiftTLAInvariant_" + spelling
            case .member(let field, let child, _, let origin):
                let role = model.fields[field.index].name.unescapedSwift
                if role == receiver { continue }
                guard case .authored = origin, let leaf = binding.suppliedRoles[role],
                      leaf.type == child.unescapedSwift, leaf.children.isEmpty,
                      spelling.hasPrefix(role + ".") else { throw unsupported() }
                // The gate prefixes the Swift spelling while retaining the
                // actual storage ID. Strip only that verified role's prefix.
                let local = String(spelling.dropFirst(role.count + 1))
                property = ".`\(role)`(.`\(local)`)"
                getter = "$0.`\(role)`._swiftTLAInvariant_" + local
            case .scheduler:
                throw unsupported()
            }
            guard claim.role == .invariant, !claim.requirements.needsMachine, !claim.requirements.needsSnapshot else {
                throw unsupported()
            }
            let formal = String(reflecting: claim.name.tla ?? spelling)
            rows.append(".invariant(\(property), name: \(formal), swiftName: \(String(reflecting: spelling)), "
                + "observesSystem: .fields) { \(getter) }")
        }
        return """
            public static var claims: [SwiftTLA.SystemClaim<Self>] {
                [\(rows.joined(separator: ",\n"))]
            }
            """
    }
}
