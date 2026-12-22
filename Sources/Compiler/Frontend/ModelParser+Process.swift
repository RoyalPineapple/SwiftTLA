import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport
import SwiftTLAGateCore

extension ParserSession {
    /// Adapt the checked turns to the scheduler's control layout.
    func registerProcess(
        _ process: StructModelSyntax.ProcessMethod, model: StructModelSyntax,
        into components: inout TLASpec
    ) throws {
        let population = try process.parameter.map { try parameterDomain($0, model: model.typeName) }
        let checked = process.checked, plan = process.plan
        let name = checked.formalName
        let turns = try checkedTurns(model, process: process, population: population, into: &components)
        let steps = turns.compactMap { $0.owner == nil ? $0.step : nil }
        // Preserve declaration order for position numbering. A stored procedure
        // has at least one turn of its own, all sharing the same checked frame.
        let frames = Dictionary(grouping: plan.turns.compactMap(\.frame), by: { $0.owner.swift })
        let declarations = try (plan.storesFrames ? model.procedures : []).map { procedure -> AlgorithmComponentModel in
            guard let frame = frames[procedure.name.text]?.first else {
                throw SourceParseDiagnostic(message: "Missing a checked procedure frame.", source: procedure.name)
            }
            let parameters = try frame.arguments.enumerated().map { index, argument -> AlgorithmProcedureParameterModel in
                guard let type = CompiledValueType.checkedStorage(argument.type),
                      let initial = AlgorithmProcedureParameterModel.initialValue(for: type) else {
                    throw SourceParseDiagnostic(message: "Missing a checked procedure argument.", source: procedure.name)
                }
                return .init(root: AlgorithmProcedureParameterModel.rootName(at: index), initial: .value(initial),
                    swiftTypeName: type.swiftType, resolvedValueType: type)
            }
            let body = turns.compactMap { $0.owner == frame.procedure ? AlgorithmComponentModel.step($0.step) : nil }
            return .procedure(.init(name: frame.procedure, parameters: parameters, components: body))
        }
        let startsFinished = plan.entry == nil
        let instructions = steps.map(AlgorithmComponentModel.step)
        // Give each instance one obligation over its turns. An unrelated input cannot
        // satisfy it, even when the process has no ID and shares the model with actions.
        if let fair = plan.turns.first(where: { $0.fairness != .none })?.fairness {
            let eligible = plan.turns.compactMap { $0.fairness == fair ? $0.action : nil }
            let strong = fair == .strong || fair == .strongEach
            components.fairness.append(fairnessGroup(eligible, strong: strong, each: checked.family != nil))
        }
        if let population, let parameter = process.parameter {
            declarationLocations.processDomains.append((parameter.domain?.positionAfterSkippingLeadingTrivia
                ?? parameter.syntax.positionAfterSkippingLeadingTrivia).utf8Offset)
            let family = AlgorithmProcessModel(typeName: population.element.swiftType, population: .family(population.domain),
                fairness: .none, components: instructions, resolvedElementType: population.element)
            components.sourceAlgorithms.append(Algorithm(model: .init(name: name, startsFinished: startsFinished,
                components: declarations + [.process(family)])))
        } else {
            components.sourceAlgorithms.append(Algorithm(model: .init(name: name, startsFinished: startsFinished,
                components: declarations + instructions)))
        }
    }
}
