import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension SwiftBackend {
    /// Walk each value under the checked receiver role. Members supply their
    /// own identity and projection. Settings participate only in identity.
    static func boundFields(_ binding: Gate.Result.Binding) throws -> (walk: String, identity: String) {
        let declaration = binding.declaration
        guard let header = binding.owner.header, let model = binding.owner.model, header.output == nil else {
            throw SourceParseDiagnostic(message: "Resolve the holder's stored fields and outputs first.", source: declaration.name)
        }
        var members: [String] = []
        var settings: [String] = []
        var own: [String] = []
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
                if property.setting { settings.append(property.name) } else { own.append(property.name) }
            }
        }

        // Use the canonical export labels. The slot on the open declaration
        // is an ordinal; the bound plan decides whether it denotes state.
        var reads: [(label: String, visit: String)] = []
        func field(_ label: String, _ path: String?, _ write: String) {
            let token = "SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: label)))!"
            let pair = path.map { "left.\($0), right.\($0)" } ?? "0, 0"
            reads.append((label, "try visitor.field(\(token), \(pair)) { \(write) }"))
        }
        for item in model.fields {
            let name = item.name.unescapedSwift
            switch item.storage {
            case .state:
                guard own.contains(name) else {
                    throw SourceParseDiagnostic(message: "Expose the checked field '\(name)' in the imported holder.",
                        source: declaration.name)
                }
                field(item.name.tla ?? name, "`\(name)`", "try $1.projected($0.tlaValue)")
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
            let key = model.fields[process.position.index].name
            let label = key.tla ?? key.unescapedSwift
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
            public var _linkedKey: SwiftTLA._LinkedKey {
                SwiftTLA._LinkedKey(structuralIdentity)
            }
            public var _linkedFormal: SwiftTLA.TLAValue {
                guard case .record(let _own) = SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(Self.self, self)) else {
                    Swift.preconditionFailure("An owned model projects a state record.")
                }
                return .record(SwiftTLA.TLARecord(_own.fields + [
                    \(children.joined(separator: ",\n"))
                ]))
            }
            """
        return (walk, identity)
    }
}
