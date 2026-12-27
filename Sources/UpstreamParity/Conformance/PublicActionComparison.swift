import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport

package struct RenderedPublicActionCheck: Sendable {
    package let name: String
    package let bundle: TLAModuleBundle
    package let invariant: String
    package let postcondition: String

    package init(name: String, bundle: TLAModuleBundle, invariant: String, postcondition: String) {
        self.name = name
        self.bundle = bundle
        self.invariant = invariant
        self.postcondition = postcondition
    }
}

extension CheckedGraphSpecification {
    static func publicActions(
        _ contracts: [FormalPublicActionContract], model: CheckedModel, exported: ExportedModule, actions: [RenderedAction],
        position: PositionProjection?, bundle: TLAModuleBundle
    ) throws -> [RenderedPublicActionCheck] {
        func state(_ projection: TLAStateProjection) throws -> [TLAName: Literal] {
            var values = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            var required = Set(exported.identifiers.variables.keys.map(\.text))
            for process in position?.processes ?? [] {
                if let native = process.native, values[native] == nil {
                    // A public State omits the private program counter. Init still
                    // chooses its real start and the action controls its successor.
                    required.remove(process.exported)
                } else {
                    try process.restore(in: &values)
                }
            }
            guard Set(values.keys) == required else {
                throw EvidenceFormatError.invalidField(record: model.name.swift, field: "public action state")
            }
            var result: [TLAName: Literal] = [:]
            for (name, swift) in exported.identifiers.variables where required.contains(name.text) {
                guard let field = model.fields.first(where: { $0.name.swift == swift }), let value = values[name.text] else {
                    throw EvidenceFormatError.invalidField(record: model.name.swift, field: name.text)
                }
                result[name] = try value.literal(of: field.type, at: field.span, missing: position?.slot(named: name.text)?.missing)
            }
            return result
        }
        return try contracts.enumerated().map { index, contract in
            let call = contract.action
            guard case .compiled = bundle.provenance,
                  let (action, name) = zip(model.actions, exported.identifiers.orderedActions).first(where: {
                      ($0.0.name.tla ?? $0.0.name.swift) == call.name
                  }),
                  actions.contains(where: { $0.emittedBaseName == name.text && $0.arguments == call.arguments }) else {
                throw FormalPublicActionContract.unsupported(contract.name, "no configured formal action for \(call)")
            }
            let arguments = try zip(call.arguments, action.parameters).map { try $0.literal(of: $1.type, at: $1.span) }
            let probe: ExportedModule.ActionProbe
            do {
                probe = try exported.actionProbe(in: model, index: index, action: name, arguments: arguments,
                    start: state(contract.start), target: contract.target.map(state),
                    overflow: contract.overflow.map { ($0.operation.rawValue, $0.operands) })
            } catch let error as ExportedModule.ActionProbeError {
                throw FormalPublicActionContract.unsupported(contract.name, "\(call): \(error)")
            }
            let check = try bundle.withProbe(.init(name: probe.module.name, tla: probe.module.tla, cfg: probe.module.configuration))
            return .init(name: contract.name, bundle: check, invariant: probe.invariant, postcondition: probe.postcondition)
        }
    }
}
