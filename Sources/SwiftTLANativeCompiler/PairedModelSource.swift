import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// Reads a pair of machines from the declaration that holds both models and their wires.
///
/// The result is the input of the combining pass, `PairedMachines.combined()`.
package enum PairedModelSource {
    /// The pair written in `declaration`, or nil when its `spec` is an ordinary one.
    package static func machines(in declaration: some DeclGroupSyntax & NamedDeclSyntax,
                                 modules: [String: TLASpec] = [:]) throws -> PairedMachines? {
        let members = declaration.memberBlock.members
        guard let specification = try PairedSpecificationSyntax.find(in: members) else { return nil }
        let pair = declaration.name.text
        let first = try member(specification.first, handle: specification.firstHandle, in: members, pair: pair,
            closure: specification.closure, modules: modules)
        let second = try member(specification.second, handle: specification.secondHandle, in: members, pair: pair,
            closure: specification.closure, modules: modules)

        var wires: [PairedMachines.Wire] = []
        var rules: [CodeBlockItemSyntax] = []
        for item in specification.closure.statements {
            guard let call = PairedSpecificationSyntax.deliveryCall(item) else {
                rules.append(item)
                continue
            }
            let delivery = try PairedSpecificationSyntax.delivery(call, in: specification)
            let fromFirst = delivery.senderHandle == first.handle
            let sender = fromFirst ? first : second, receiver = fromFirst ? second : first
            guard sender.model.source.effects != nil else {
                throw SourceParseDiagnostic(message: "'\(sender.typeName)' declares no effects, so it has nothing to deliver.",
                    source: call)
            }
            guard let actions = receiver.model.source.header?.actions,
                  let declared = receiver.model.sourceMetadata.enums.first(where: { $0.typeName == actions }) else {
                throw SourceParseDiagnostic(message: "'\(receiver.typeName)' registers no actions, so it cannot take a message.",
                    source: call)
            }
            guard case .string(let label)? = declared.value(named: delivery.action) else {
                throw SourceParseDiagnostic(
                    message: "'\(delivery.action)' is not an action of '\(receiver.typeName)'. Its actions: "
                        + declared.cases.map(\.name).joined(separator: ", ") + ".",
                    source: call)
            }
            wires.append(.init(from: fromFirst ? .first : .second, effect: delivery.effect, action: label,
                unaccepted: delivery.discardsUnaccepted ? .discard : .fail))
        }
        if let rule = rules.first {
            throw SourceParseDiagnostic(message: "A pair reads Deliver statements only.", source: rule)
        }
        return PairedMachines(name: pair,
            first: .init(role: first.handle, model: first.model.specification),
            second: .init(role: second.handle, model: second.model.specification),
            wires: wires, capacity: specification.capacity ?? PairedMachines.defaultCapacity)
    }

    private struct Member {
        let typeName: String
        let handle: String
        let model: TLASpecVerifier.ParsedModel
    }

    private static func member(_ name: String, handle: String, in members: MemberBlockItemListSyntax, pair: String,
                               closure: ClosureExprSyntax, modules: [String: TLASpec]) throws -> Member {
        let declaration = try PairedSpecificationSyntax.nestedModel(named: name, in: members, pair: pair, at: closure)
        return Member(typeName: name, handle: handle, model: try TLASpecVerifier.parsedModel(declaration, modules: modules))
    }
}
