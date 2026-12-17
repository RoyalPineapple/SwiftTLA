import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// The Swift names a pair's generated members need from its two models.
package struct PairedModelSurface: Sendable {
    /// The name of the generated machine that the checker walks: every step of both models and every delivery.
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
    }

    struct Member: Sendable {
        let role: String
        let queue: VariableID
        let typeName: String
        let stateType: String
        let hasEffects: Bool
        /// The number of cases of the model's action type. A case without a Do step has no step in the pair.
        let actionCaseCount: Int
        let fields: [Field]
        let steps: [Step]
        /// The model's own struct, when the machine can build it and call its `@Action` methods.
        let authored: GeneratedSurface.AuthoredStruct?
        /// The signatures of the requests that a wire delivers, sorted. The combined model puts them in `queue`.
        let wiredEffects: [String]
    }

    let first: Member
    let second: Member
    let capacity: Int
    /// The delivery and discard steps, in the order the generated session tries them.
    let deliverySteps: [String]

    var members: [Member] { [first, second] }
    var hasEffects: Bool { members.contains(where: \.hasEffects) }

    /// The argument labels of each combined step, as its model's action case declares them.
    var payloadLabels: [String: [String]] {
        Dictionary(uniqueKeysWithValues: members.flatMap(\.steps).filter { !$0.payload.isEmpty }.map {
            ($0.step, $0.payload.map(\.label))
        })
    }
}

extension PairedModelSource.Reading {
    func surface(of combined: TLASpec, layout: DeclTable) throws -> PairedModelSurface {
        let first = try Self.member(self.first, in: layout, combined: combined)
        let second = try Self.member(self.second, in: layout, combined: combined)
        let memberSteps = Set((first.steps + second.steps).map(\.step))
        return PairedModelSurface(first: first, second: second, capacity: machines.capacity,
            deliverySteps: combined.sourceAtomicSteps.map(\.model.label.name).filter { !memberSteps.contains($0) })
    }

    private static func member(_ member: PairedModelSource.Member, in layout: DeclTable,
                               combined: TLASpec) throws -> PairedModelSurface.Member {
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
                payload: zip(labels, step.bindings).map { ($0, $1.generatedSwiftType == "String") })
        }
        let queueName = PairedMachines.queueName(from: member.handle)
        guard let queue = layout.variables.first(where: { $0.declaration.name == queueName && $0.declaration.origin == .compiler }) else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.pair.\(member.handle)", expected: "the compiler-owned outgoing queue for this role",
                actual: "no compiler declaration named '\(queueName)'", nextSafeAction: "Report the missing queue in the combined model.")
        }
        // The combining pass decided which requests a wire takes: its own steps append exactly those to the queue.
        let ownSteps = Set(steps.map(\.step))
        var wired: Set<String> = []
        for step in combined.sourceAtomicSteps where ownSteps.contains(step.model.label.name) {
            PairedMachines.visit(step.model.statements) { statement in
                guard case .set(target: .root(queueName), value: .tupleAppend(.variable(queueName), .tupleLiteral(let parts))) = statement,
                      parts.count == 2, case .value(.string(let signature)) = parts[0] else { return }
                wired.insert(signature)
            }
        }
        return .init(role: member.handle, queue: queue.id, typeName: member.typeName, stateType: state,
            hasEffects: model.source.effects != nil,
            actionCaseCount: payloadLabels.count,
            fields: member.specification.variables.filter { !$0.isControl }.map {
                .init(name: $0.name, variable: PairedMachines.variableName(role: member.handle, field: $0.name),
                    isString: $0.resolvedValueType == .string)
            }, steps: steps, authored: member.authored, wiredEffects: wired.sorted())
    }
}
