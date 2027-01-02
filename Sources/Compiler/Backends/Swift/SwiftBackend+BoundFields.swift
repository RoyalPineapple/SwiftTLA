import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate
import struct SwiftTLAExport.FormalNames

extension SwiftBackend {
    /// Walk each value under the checked receiver role. Members supply their
    /// own identity and projection. Settings participate only in identity.
    static func boundFields(_ binding: Gate.Result.Binding) throws -> (walk: String, identity: String, names: [String]) {
        let declaration = binding.declaration
        guard let header = binding.owner.header, let model = binding.owner.model, header.output == nil else {
            throw SourceParseDiagnostic(message: "Resolve the holder's stored fields and outputs first.", source: declaration.name)
        }
        var members: [String] = []
        var settings: [String] = []
        var own: [String: Gate.StoredProperty] = [:]
        var children: [String] = []
        for (index, item) in declaration.memberBlock.members.enumerated() {
            if let role = header.memberRoles[index] {
                guard !role.isLinked, let property = Gate.StoredProperty(item),
                      let supplied = header.suppliedType(at: index), let child = binding.suppliedRoles[property.name],
                      child.children.isEmpty || supplied.genericArgumentClause == nil else {
                    throw SourceParseDiagnostic(message: "Project a fixed owned member with a checked field witness.", source: item)
                }
                let name = property.name
                let read = "self.`\(name)`"
                let value = supplied.genericArgumentClause == nil ? read + "._linkedFormal"
                    : "SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(Swift.type(of: \(read)), \(read)))"
                members.append(name)
                children.append(".init(\(String(reflecting: name)), \(value))")
            } else if let property = Gate.StoredProperty(item) {
                if property.setting { settings.append(property.name) } else { own[property.name] = property }
            }
        }

        // Use the canonical export labels. The slot on the open declaration
        // is an ordinal; the bound plan decides whether it denotes state.
        var reads: [(label: String, visit: String)] = []
        func token(_ label: String) -> String {
            "SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: label)))!"
        }
        func field(_ label: String, _ path: String?, _ write: String) {
            let read = path.map { "model.\($0)" } ?? "0"
            reads.append((label, "try visitor.field(\(token(label)), { model in \(read) }) { \(write) }"))
        }
        let formalNames = try FormalNames(model)
        for (index, item) in model.fields.enumerated() {
            let name = item.name.unescapedSwift
            switch item.storage {
            case .state:
                guard let property = own[name] else {
                    throw SourceParseDiagnostic(message: "Expose the checked field '\(name)' in the imported holder.",
                        source: declaration.name)
                }
                let label = formalNames.fields[index].text
                if let visit = property.boundFieldVisit {
                    reads.append((label, "try Self.\(visit)(\(token(label)), into: &visitor)"))
                } else {
                    field(label, "`\(name)`", "try $1.projected($0.tlaValue)")
                }
            case .owned:
                guard members.contains(name) else {
                    throw SourceParseDiagnostic(message: "An owned field needs its checked role.", source: declaration.name)
                }
            case .position: continue
            default:
                throw SourceParseDiagnostic(message: "This bound holder needs extra transition or saved storage.", source: declaration.name)
            }
        }
        for process in binding.owner.processes where process.path.isEmpty {
            guard process.family == nil, let plan = process.plan, plan.entry == 0, !plan.turns.isEmpty,
                  plan.locals.isEmpty, !plan.storesFrames, plan.waiting == nil,
                  process.positions.cases.count == plan.turns.count + 1 else {
                throw SourceParseDiagnostic(message: "This process needs bound frame storage.", source: declaration.name)
            }
            let label = formalNames.fields[process.position.index].text
            let places = process.positions.cases.map { String(reflecting: $0.text) }
            let slot = "_swiftTLAPosition_" + process.name.unescapedSwift
            if plan.canOmitPosition {
                // A fixed location is still part of the exported state.
                field(label, nil, "try $1.string(\(places[0]))")
            } else {
                field(label, slot, "try $1.string([\(places.joined(separator: ", "))][$0])")
            }
        }

        let visits = reads.sorted { $0.label.utf8.lexicographicallyPrecedes($1.label.utf8) }.map(\.visit)
        let walk = binding.receivers.isEmpty ? ""
            : holderFields("Self", read: visits, settings: settings, members: members)
        let identity = """
            public var _linkedFormal: SwiftTLA.TLAValue {
                SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(Self.self, self), members: [
                    \(children.joined(separator: ",\n"))
                ])
            }
            """
        return (walk, identity, reads.map(\.label) + members)
    }
}
