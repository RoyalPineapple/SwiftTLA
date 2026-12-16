import Foundation
import Crypto
import SwiftTLA

/// Encodes the lowered declaration plan with unambiguous field boundaries.
struct CanonicalSpecificationEncoder {
    private var output = ""
    private var preservesActionEvaluation = false

    mutating func encode(_ spec: TLASpec) -> String {
        specification(spec)
        return output
    }

    private mutating func field(_ name: String, _ value: String) {
        output += "\(name.utf8.count):\(name)\(value.utf8.count):\(value)"
    }

    private mutating func list<T>(_ name: String, _ values: [T], _ encode: (T) -> String) {
        field("\(name).count", String(values.count))
        for (index, value) in values.enumerated() {
            field("\(name)[\(index)]", encode(value))
        }
    }

    private mutating func specification(_ spec: TLASpec) {
        preservesActionEvaluation = !spec.checkingRegisters.isEmpty
        field("spec.name", spec.name)
        let layout = DeclTable(source: spec)
        field("declarationLayout", layout.canonicalEncoding(
            actions: SourceActionDeclarations(spec.actions, controlLocations: layout.controlLocations)))
        list("variables", spec.variables, canonicalVariable)
        let controlFields = spec.variables.filter(\.isControl).map(\.name)
        if !controlFields.isEmpty { list("controlFields", controlFields) { $0 } }
        let constants = spec.constants.sorted { $0.name < $1.name }.map {
            node("constant", [$0.name, canonicalValue($0.value)])
        }
        list("constants", constants) { $0 }
        if !spec.checkingRegisters.isEmpty {
            let registers = spec.checkingRegisters.map {
                node("checkingRegister", [$0.reference.name, $0.swiftType, canonicalExpression($0.initial)])
            }
            list("checkingRegisters", registers) { $0 }
        }
        if !spec.parameters.isEmpty {
            let parameters = spec.parameters.map {
                node("parameter", [$0.reference.name, $0.swiftType, canonicalExpression($0.domain)] + ($0.reference.tlaName.map { [$0] } ?? []))
            }
            list("parameters", parameters) { $0 }
        }
        let formalParameters = spec.formalParameters.map {
            node("formal-parameter", [$0.name, $0.kind.rawValue])
        }
        if !spec.stateViews.isEmpty {
            let views = spec.stateViews.map { node("view", [$0.name, canonicalExpression($0.expression)]) }
            list("views", views) { $0 }
        }
        if !spec.namedPostconditions.isEmpty {
            let postconditions = spec.namedPostconditions.map {
                node("postcondition", [$0.swiftName, $0.name, canonicalExpression($0.expression)])
            }
            list("postconditions", postconditions) { $0 }
        }
        if !spec.validationScenarios.isEmpty {
            let properties = layout.properties
            let scenarios = spec.validationScenarios.map { scenario in
                node("scenario", [scenario.name,
                    canonicalList(scenario.bindings.map { node("binding", [$0.parameter.name, canonicalExpression($0.value)]) }),
                    canonicalList(scenario.expectations.map { expectation in
                        let property = properties.first { $0.reference == expectation.property }
                        return node("expect", [canonicalOptional(property.map { String($0.id.ordinal) }), expectation.expected.rawValue])
                    }),
                    canonicalList(scenario.deadlockExpectations.map(\.rawValue)),
                    canonicalList(scenario.propertySelections.map { selected in
                        canonicalList(selected.map { reference in
                            canonicalOptional(properties.first { $0.reference == reference }.map { String($0.id.ordinal) })
                        })
                    }),
                    canonicalList(scenario.deadlockSelections.map { String($0) }),
                    canonicalList(scenario.behaviorSelections.map(\.rawValue)),
                    canonicalList(scenario.fairnessProfileSelections.map { reference in
                        String(spec.fairnessProfiles.firstIndex(where: { $0.reference == reference }) ?? -1)
                    }),
                    canonicalList(scenario.checkingModeSelections.map(\.rawValue)),
                    canonicalList(scenario.symmetrySelections.map { reference in
                        String(spec.symmetrySets.firstIndex(where: { $0.reference == reference }) ?? -1)
                    }),
                    canonicalList(scenario.viewSelections.map(canonicalExpression)),
                    canonicalList(scenario.postconditionSelections.map {
                        node("postcondition", [$0.name ?? "", canonicalExpression($0.condition), $0.expected.rawValue])
                    })])
            }
            list("validation", scenarios) { $0 }
        }
        if !spec.fairnessProfiles.isEmpty {
            let profiles = spec.fairnessProfiles.map { profile in
                node("fairnessProfile", [profile.name,
                    canonicalList(profile.excludedLabels.map(\.name))])
            }
            list("fairnessProfiles", profiles) { $0 }
        }
        list("formalParameters", formalParameters) { $0 }
        list("actions", spec.actions, canonicalAction)
        let invariants = spec.invariants.map {
            node("invariant", [$0.name, canonicalExpression($0.body)])
        }
        list("invariants", invariants) { $0 }
        list("initialInvariantSelections", spec.initialInvariantSelections) { selected in
            String(spec.invariants.firstIndex(where: { $0.reference == selected }) ?? -1)
        }
        if !spec.reachabilityProperties.isEmpty {
            let reachability = spec.reachabilityProperties.map {
                node("reachable", [$0.name, canonicalExpression($0.body)])
            }
            list("reachability", reachability) { $0 }
        }
        let temporalProperties = spec.temporalProperties.map {
            var fields = [$0.name, canonicalTemporal($0.expr)]
            if !$0.bindings.isEmpty {
                fields.append(node("bindings", $0.bindings.map {
                    node("binding", [$0.name, canonicalExpression($0.domain), canonicalOptional($0.generatedSwiftType)])
                }))
            }
            return node("temporal", fields)
        }
        list("temporal", temporalProperties) { $0 }
        list("fairness", spec.fairness, canonicalFairness)
        let assumption = spec.assumptions.map(\.expression).reduce(nil as StateExpr?) { partial, expression in
            partial.map { .and($0, expression) } ?? expression
        }
        field("assume", canonicalOptional(assumption.map(canonicalExpression)))
        field("checkDeadlock", node("bool", [String(spec.checkDeadlock)]))
        list("extendsModules", spec.extendsModules) { $0.rawValue }
        let constraint = spec.constraints.map(\.expression).reduce(nil as StateExpr?) { partial, expression in
            partial.map { .and($0, expression) } ?? expression
        }
        field("constraint", canonicalOptional(constraint.map(canonicalExpression)))
        let actionConstraint = spec.actionConstraints.map(\.expression).reduce(nil as StateExpr?) { partial, expression in
            partial.map { .and($0, expression) } ?? expression
        }
        field("actionConstraint", canonicalOptional(actionConstraint.map(canonicalExpression)))
        let recursiveFunctions = spec.recursiveFuncs.map {
            node("recursive-function", [$0.name, canonicalList($0.params), canonicalExpression($0.body)])
        }
        list("recursiveFuncs", recursiveFunctions) { $0 }
        let formalOperators = spec.formalOperatorDefinitions.map(canonicalFormalOperatorDefinition)
        list("formalOperators", formalOperators) { $0 }
        list("imports", spec.imports) { imported in
            var nested = CanonicalSpecificationEncoder()
            return nested.encode(imported)
        }
        let importConfigurations = spec.importConfigurations.map { configuration in
            node("import-configuration", [
                configuration.moduleName,
                canonicalList(configuration.replacements.map {
                    node("replacement", [$0.operatorName, $0.definitionName, canonicalExpression($0.expression)])
                })
            ])
        }
        list("importConfigurations", importConfigurations) { $0 }
        let moduleInstances = spec.moduleInstances.map { instance in
            var nested = CanonicalSpecificationEncoder()
            return node("module-instance", [
                instance.name,
                nested.encode(instance.module),
                canonicalList(instance.arguments.map {
                    node("instance-argument", [$0.parameter, canonicalExpression($0.value)])
                })
            ])
        }
        list("moduleInstances", moduleInstances) { $0 }
        let refinements = spec.refinements.map { refinement in
            let target: String
            switch refinement.operator {
            case .spec: target = "spec"
            case .liveSpec: target = "liveSpec"
            case .liveSpecEquals: target = "liveSpecEquals"
            }
            return node("refinement", [
                refinement.name,
                refinement.instance.namespace,
                target,
                canonicalList(refinement.mappings.map {
                    node("refinement-mapping", [$0.target, canonicalExpression($0.source)])
                })
            ])
        }
        list("refinements", refinements) { $0 }
        let generatedInstances = spec.generatedModelInstances.map { instance in
            node("generated-instance", [instance.name, instance.targetModelType,
                canonicalList(instance.fieldBindings.map {
                    node($0.projected ? "projected-bind" : "bind", [$0.fieldName, canonicalExpression($0.source)])
                })])
        }
        list("generatedInstances", generatedInstances) { $0 }
        let generatedRefinements = spec.generatedRefinements.map { refinement in
            node("generated-refinement", [refinement.name, refinement.instanceName, refinement.behavior.rawValue,
                canonicalList(refinement.fieldMappings.map {
                    node("map", [$0.fieldName, canonicalExpression($0.source), $0.projected ? "projected" : "exact"])
                })])
        }
        list("generatedRefinements", generatedRefinements) { $0 }
        let symmetrySets = spec.symmetrySets.map { set in
            let domain: String
            switch set.domain {
            case .finite(let values): domain = node("finite", [canonicalList(values.map(canonicalValue).sorted())])
            case .parameter(let reference): domain = node("parameter", [reference.name])
            case .independentParameters(let first, let second):
                domain = node("independent-parameters", [first.name, second.name])
            }
            return node("symmetry-set", [set.variableName, domain])
        }
        list("symmetrySets", symmetrySets) { $0 }
    }

    private func canonicalVariable(_ variable: NamedVar) -> String {
        return node("variable", [
            variable.name,
            canonicalInitialization(variable.initialization),
            canonicalOptional(variable.generatedSwiftType),
            canonicalOptional(variable.resolvedValueType.map(nativeTypeKey))
        ] + (variable.tlaName.map { [$0] } ?? []))
    }

    private func canonicalInitialization(_ initialization: VariableInitialization) -> String {
        switch initialization {
        case .value(let value): return node("value", [canonicalValue(value)])
        case .expression(let expression): return node("expression", [canonicalExpression(expression)])
        case .memberOf(let set): return node("member-of", [canonicalExpression(set)])
        case .closed(let expression): return node("closed", [canonicalExpression(expression)])
        }
    }

    private func canonicalAction(_ action: NamedAction) -> String {
        return node("action", [
            action.name,
            canonicalActionExpression(action.body, displacedAssignmentTargets: action.displacedAssignmentTargets),
            canonicalList(action.bindings.map {
                node("action-binding", [
                    $0.name,
                    $0.literalMembers.map { canonicalList($0.map(canonicalValue)) }
                        ?? node("domain", [canonicalExpression($0.domain)]),
                    canonicalOptional($0.generatedSwiftType)
                ])
            })
        ])
    }

    private func canonicalValue(_ value: TLAValue) -> String {
        switch value {
        case .int(let value): return node("int", [String(value)])
        case .bool(let value): return node("bool", [String(value)])
        case .string(let value): return node("string", [value])
        case .constant(let value): return node("constant", [value])
        case .set(let values): return node("set", [canonicalList(values.map(canonicalValue).sorted())])
        case .tuple(let values): return node("tuple", [canonicalList(values.map(canonicalValue))])
        case .record(let values):
            return node("record", [canonicalList(values.fields.map {
                node("record-entry", [$0.name, canonicalValue($0.value)])
            })])
        case .function(let values):
            return node("function", [canonicalList(values.map {
                node("function-entry", [canonicalValue($0.key), canonicalValue($0.value)])
            }.sorted())])
        }
    }

    private func canonicalExpression(_ expression: StateExpr) -> String {
        node("expression", [alphaKey(expression)])
    }

    private func canonicalActionExpression(
        _ expression: ActionExpr,
        bindingNames: [String] = [],
        displacedAssignmentTargets: [String: String] = [:]
    ) -> String {
        node("action", [alphaKey(expression, bindingNames: bindingNames,
            preservingEvaluation: preservesActionEvaluation, displacedAssignmentTargets: displacedAssignmentTargets)])
    }

    private func canonicalTemporal(_ expression: TemporalCondition<StateExpr>) -> String {
        node("temporal", [alphaKey(expression)])
    }

    private func canonicalFairness(_ value: FairnessCondition) -> String {
        switch value {
        case .projected(let condition, let projection):
            return node("projectedFairness", [canonicalFairness(condition), alphaKey(projection)])
        case .weakFairness(let action): return node("weakFairness", [action])
        case .strongFairness(let action): return node("strongFairness", [action])
        case .weakFairnessNextPreserving(let value): return node("weakFairnessNextPreserving", [alphaKey(value)])
        case .weakFairnessNext: return node("weakFairnessNext", [])
        case .strongFairnessNext: return node("strongFairnessNext", [])
        case .weakFairnessActionCall(let action): return node("weakFairnessActionCall", [canonicalActionCall(action)])
        case .strongFairnessActionCall(let action): return node("strongFairnessActionCall", [canonicalActionCall(action)])
        case .weakFairnessEachAction(let action): return node("weakFairnessEachAction", [action])
        case .strongFairnessEachAction(let action): return node("strongFairnessEachAction", [action])
        case .weakFairnessActionGroup(let actions): return node("weakFairnessActionGroup", actions)
        case .strongFairnessActionGroup(let actions): return node("strongFairnessActionGroup", actions)
        case .weakFairnessEachActionGroup(let actions): return node("weakFairnessEachActionGroup", actions)
        case .strongFairnessEachActionGroup(let actions): return node("strongFairnessEachActionGroup", actions)
        }
    }

    private func canonicalFormalOperatorDefinition(_ definition: FormalOperatorDefinition) -> String {
        var next = 0
        var environment: [String: String] = [:]
        let parameters = definition.parameters.map { parameter -> String in
            let (canonical, extended) = fresh(parameter.name, environment: environment, next: &next)
            environment = extended
            switch parameter {
            case .value(_, let typeName):
                let signature = typeName.map { [canonicalOptional($0)] } ?? []
                return node("valueParameter", [canonical] + signature)
            case .operator(_, let arity):
                return node("operatorParameter", [canonical, String(arity)])
            }
        }
        let tag = definition.evaluatesArgumentsEagerly ? "swift-operator-definition" : "operator-definition"
        let result = definition.declaredResultType.map { [node("result-type", [nativeTypeKey($0)])] } ?? []
        return node(tag, [
            definition.name,
            canonicalList(parameters),
            node("expression", [stateKey(definition.body, environment: environment, next: &next)])
        ] + result)
    }
    private func canonicalActionCall(_ value: FormalActionCall) -> String { node("actionCall", [value.name, canonicalList(value.arguments.map(canonicalValue))]) }
    private func canonicalList(_ values: [String]) -> String { node("list", values) }
    private func canonicalOptional(_ value: String?) -> String {
        value.map { node("some", [$0]) } ?? node("none", [])
    }
    private func node(_ tag: String, _ fields: [String]) -> String {
        ([tag, String(fields.count)] + fields).map { "\($0.utf8.count):\($0)" }.joined()
    }
}
