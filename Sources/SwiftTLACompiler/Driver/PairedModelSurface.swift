import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// The Swift names the generated members of a pair or a system need from its models.
package struct PairedModelSurface: Sendable {
    /// The name of the generated machine that the checker walks: every step of every model and every delivery.
    static let interleavingName = "Interleaving"
    /// The name of the generated effects family that routes each unwired request to its model's receiver.
    static let requestsName = "Requests"

    struct Field: Sendable {
        /// The field's name in the model's authored State.
        let name: String
        /// The combined model's variable.
        let variable: String
        let isString: Bool
    }

    struct Step: Sendable {
        /// The Swift name of the model's action case.
        let caseName: String
        /// The combined model's step.
        let step: String
        /// The action's arguments in order. A label is `_` for an unlabeled argument.
        let payload: [(label: String, isString: Bool)]
        /// Whether the outside world may send the action. A system's action with a wire into it is no input:
        /// its step never runs on its own, and a delivery runs the author's method instead.
        let isInput: Bool
    }

    /// One queue of the combined model.
    struct Queue: Sendable {
        let id: VariableID
        /// How a report names the queue.
        let label: String
        /// The signatures of the requests the queue takes, sorted.
        let signatures: [String]
    }

    struct Member: Sendable {
        let role: String
        let typeName: String
        let stateType: String
        let hasEffects: Bool
        /// The number of cases of the model's action type. A case without a Do step has no step in the pair.
        let actionCaseCount: Int
        let fields: [Field]
        let steps: [Step]
        /// The model's own struct, when the machine can build it and call its `@Action` methods.
        let authored: GeneratedSurface.AuthoredStruct?
        /// The queues that this model's wired requests join: one in a pair, one for each wire from it in a system.
        let outgoing: [Queue]
    }

    /// A message one model sends and another takes: the step that delivers it and the step that discards it.
    struct Delivery: Sendable {
        let deliveryStep: String
        /// Nil when an unaccepted message waits or is a failure, not a discard.
        let discardStep: String?
        /// The queue that holds the message.
        let queue: VariableID
        /// The signature the message carries in the queue.
        let signature: String
        /// The combined model's own step of the receiver, whose method takes the message's arguments.
        let receiverStep: String
    }

    let members: [Member]
    /// A system has no application machine yet: it is checked, not run.
    let isSystem: Bool
    let capacity: Int
    /// Each wire, as the combining pass routes it, in the order of its steps.
    let deliveries: [Delivery]

    /// Every queue, in the order of the members.
    var queues: [Queue] { members.flatMap(\.outgoing) }
    /// The delivery and discard steps, in the order the generated session tries them.
    var deliverySteps: [String] { deliveries.flatMap { [$0.deliveryStep] + ($0.discardStep.map { [$0] } ?? []) } }
    var hasEffects: Bool { members.contains(where: \.hasEffects) }

    /// The argument labels of each combined step, as its model's action case declares them.
    var payloadLabels: [String: [String]] {
        Dictionary(uniqueKeysWithValues: members.flatMap(\.steps).filter { !$0.payload.isEmpty }.map {
            ($0.step, $0.payload.map(\.label))
        })
    }
}

extension PairedModelSource.Reading {
    func surface(layout: DeclTable) throws -> PairedModelSurface {
        // The combining pass decided which requests a wire takes and which queue holds them.
        let routes = try machines.routes()
        func queueID(_ name: String) throws -> VariableID {
            guard let queue = layout.variables.first(where: { $0.declaration.name == name && $0.declaration.origin == .compiler })
            else {
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                    path: "native.pair.\(name)", expected: "the compiler-owned queue",
                    actual: "no compiler declaration named '\(name)'", nextSafeAction: "Report the missing queue in the combined model.")
            }
            return queue.id
        }
        let queues = machines.queues
        let members = try self.members.enumerated().map { index, member in
            // A pair has a queue for each member, a system one for each wire; each queue has one sender.
            let outgoing = try queues.filter { queue in
                machines.shape == .pair ? queue.name == PairedMachines.queueName(from: member.handle)
                    : routes.contains { $0.senderIndex == index && $0.queue == queue }
            }.map { queue in
                PairedModelSurface.Queue(id: try queueID(queue.name), label: queue.label,
                    signatures: Set(routes.filter { $0.queue == queue }.map(\.signature)).sorted())
            }
            return try Self.member(member, index: index, machines: machines, outgoing: outgoing)
        }
        let deliveries = try routes.map { route in
            PairedModelSurface.Delivery(deliveryStep: route.deliveryStep, discardStep: route.discardStep,
                queue: try queueID(route.queue.name), signature: route.signature,
                receiverStep: PairedMachines.stepName(role: members[route.receiverIndex].role, label: route.receiverStep))
        }
        return PairedModelSurface(members: members, isSystem: machines.shape == .system, capacity: machines.capacity,
            deliveries: deliveries)
    }

    private static func member(_ member: PairedModelSource.Member, index: Int, machines: PairedMachines,
                               outgoing: [PairedModelSurface.Queue]) throws -> PairedModelSurface.Member {
        let model = member.model
        guard let header = model.source.header, let state = header.state, let actions = header.actions,
              let actionDeclaration = model.members.compactMap({ $0.decl.as(EnumDeclSyntax.self) })
                .first(where: { $0.name.text == actions }) else {
            throw SourceParseDiagnostic(
                message: "'\(member.typeName)' must supply state and independent actions to the pair.",
                source: model.source.closure,
                nextSafeAction: "Declare stored state and @Action methods on the nested @TLAModel struct.")
        }
        var payloadLabels: [String: [String]] = [:]
        for element in actionDeclaration.memberBlock.members.compactMap({ $0.decl.as(EnumCaseDeclSyntax.self) }).flatMap(\.elements) {
            payloadLabels[element.name.sourceIdentifierName] = element.parameterClause?.parameters.map {
                $0.firstName?.sourceIdentifierName ?? "_"
            } ?? []
        }
        var caseNames = model.parsed.authoredActionNames.mapValues { String($0.split(separator: ".").last ?? "") }
        for declared in model.sourceMetadata.enums where declared.typeName == actions || declared.typeName == actions + ".Label" {
            for entry in declared.cases {
                if case .string(let label) = entry.value, caseNames[label] == nil { caseNames[label] = entry.name }
            }
        }
        let steps = try member.specification.sourceAtomicSteps.map { step -> PairedModelSurface.Step in
            let label = step.model.label.name
            guard let caseName = caseNames[label], let labels = payloadLabels[caseName], labels.count == step.bindings.count else {
                throw SourceParseDiagnostic(
                    message: "The generated action case for '\(label)' in '\(member.typeName)' must have one argument "
                        + "for every parameter of its @Action method.",
                    source: model.source.closure)
            }
            return .init(caseName: caseName, step: PairedMachines.stepName(role: member.handle, label: label),
                payload: zip(labels, step.bindings).map { ($0, $1.generatedSwiftType == "String") },
                isInput: machines.isInput(member: index, step: label))
        }
        return .init(role: member.handle, typeName: member.typeName, stateType: state,
            hasEffects: model.source.effects != nil,
            actionCaseCount: payloadLabels.count,
            fields: member.specification.variables.filter { !$0.isControl }.map {
                .init(name: $0.name, variable: PairedMachines.variableName(role: member.handle, field: $0.name),
                    isString: $0.resolvedValueType == .string)
            }, steps: steps, authored: member.authored, outgoing: outgoing)
    }
}
