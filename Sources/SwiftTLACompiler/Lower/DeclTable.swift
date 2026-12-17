import SwiftTLA

package struct CompiledDeclaration: Hashable, Sendable {
    package enum Kind: String, Hashable, Sendable {
        case variable
        case action
        case invariant
        case reachability
        case temporalProperty
        case refinement
    }

    package let kind: Kind
    package let name: String
    package let sourceOffset: Int?
    package let origin: VariableOrigin

    init(
        kind: Kind,
        name: String,
        sourceOffset: Int?,
        origin: VariableOrigin = .source
    ) {
        self.kind = kind
        self.name = name
        self.sourceOffset = sourceOffset
        self.origin = origin
    }
}

package struct CompiledVariableLayout: Hashable, Sendable {
    package let id: VariableID
    package let declaration: CompiledDeclaration
    package let displayLabel: String?
    package let generatedSwiftType: String?
    package let resolvedValueType: CompiledValueType?
    package let authoredSwiftType: AuthoredSwiftType?
    package fileprivate(set) var preferredValue: CompiledValue?
    package fileprivate(set) var formalName: String
    package let isControl: Bool
    package var exposesPublicState: Bool { declaration.origin == .source && !isControl }

    init(id: VariableID, declaration: CompiledDeclaration, displayLabel: String?,
         generatedSwiftType: String?, resolvedValueType: CompiledValueType?,
         authoredSwiftType: AuthoredSwiftType? = nil, formalName: String? = nil, isControl: Bool = false) {
        self.id = id
        self.declaration = declaration
        self.displayLabel = displayLabel
        self.generatedSwiftType = generatedSwiftType
        self.resolvedValueType = resolvedValueType
        self.authoredSwiftType = authoredSwiftType
        self.formalName = formalName ?? declaration.name
        self.isControl = isControl
    }
}

package struct CompiledPropertyLayout: Hashable, Sendable {
    package let id: PropertyID
    package let declaration: CompiledDeclaration
    package let reference: PropertyReference?
    package let formalName: String

    init(id: PropertyID, declaration: CompiledDeclaration, reference: PropertyReference?, formalName: String? = nil) {
        self.id = id
        self.declaration = declaration
        self.reference = reference
        self.formalName = formalName ?? declaration.name
    }
}

struct CompiledProcedureLayout: Hashable, Sendable {
    let id: ProcedureID
    let algorithm: String
    let name: String
    let sourceOffset: Int?
}

package struct CompiledControlLocation: Hashable, Sendable {
    package let id: ControlLocationID
    package let owner: ControlOwner
    package let sourceName: String
    package let renderedName: String
    package var formalName: String
}

struct CompiledModuleInstanceLayout: Hashable, Sendable {
    let id: ModuleInstanceID
    let namespace: String
    let formalName: String
    let moduleName: String
}

package struct DeclTable: Hashable, Sendable {
    package private(set) var specificationName = "Spec"
    package var properties: [CompiledPropertyLayout] {
        stateProperties + temporalProperties + refinementProperties + generatedRefinementProperties
    }

    package func propertyDisplayName(_ id: PropertyID) -> String? {
        let property = properties.first { $0.id == id }
        return property?.reference?.displayLabel ?? property?.declaration.name
    }

    package let parameters: [CompiledParameterLayout]
    package let checkingRegisters: [CompiledCheckingRegisterLayout]
    package private(set) var variables: [CompiledVariableLayout]
    // A selected empty State has no field on which to store its preference.
    private(set) var hasEmptyPreferredStart = false
    private(set) var stateProperties: [CompiledPropertyLayout]
    private(set) var temporalProperties: [CompiledPropertyLayout]
    private(set) var refinementProperties: [CompiledPropertyLayout]
    private(set) var generatedRefinementProperties: [CompiledPropertyLayout]
    let procedures: [CompiledProcedureLayout]
    package let controlLocations: [CompiledControlLocation]
    private(set) var moduleInstances: [CompiledModuleInstanceLayout]

    /// Each table is one pass over its source array, and renaming keeps the order. So a table and its source array
    /// agree by position, which is how the lowerer pairs a declaration with the identity given to it here.
    init(source spec: TLASpec) {
        checkingRegisters = spec.checkingRegisters.enumerated().map {
            .init(id: CheckingRegisterID(ordinal: $0.offset), reference: $0.element.reference,
                swiftType: $0.element.swiftType)
        }
        parameters = spec.parameters.enumerated().map {
            .init(binder: BinderID(ordinal: $0.offset), reference: $0.element.reference,
                swiftType: $0.element.swiftType)
        }
        variables = spec.variables.enumerated().map { ordinal, variable in
            return CompiledVariableLayout(
                id: VariableID(ordinal: ordinal),
                declaration: .init(
                    kind: .variable,
                    name: variable.name,
                    sourceOffset: nil,
                    origin: variable.origin
                ),
                displayLabel: variable.displayLabel,
                generatedSwiftType: variable.generatedSwiftType,
                resolvedValueType: variable.resolvedValueType,
                authoredSwiftType: variable.authoredSwiftType, formalName: variable.tlaName, isControl: variable.isControl
            )
        }
        let controlLocations = Self.controlLocations(
            in: spec.sourceAlgorithms,
            actions: spec.actions,
            hasProgramCounter: spec.variables.contains { $0.origin == .programCounter }
        )
        stateProperties = (spec.invariants + spec.reachabilityProperties).enumerated().map { ordinal, invariant in
            .init(
                id: .init(ordinal: ordinal),
                declaration: .init(kind: ordinal < spec.invariants.count ? .invariant : .reachability, name: invariant.name, sourceOffset: nil),
                reference: invariant.reference
            )
        }
        let statePropertyCount = stateProperties.count
        temporalProperties = spec.temporalProperties.enumerated().map { ordinal, temporal in
            .init(
                id: .init(ordinal: statePropertyCount + ordinal),
                declaration: .init(kind: .temporalProperty, name: temporal.name, sourceOffset: nil),
                reference: temporal.reference
            )
        }
        let temporalPropertyCount = temporalProperties.count
        refinementProperties = spec.refinements.enumerated().map { ordinal, refinement in
            .init(id: .init(ordinal: statePropertyCount + temporalPropertyCount + ordinal),
                declaration: .init(kind: .refinement, name: refinement.name, sourceOffset: nil),
                reference: refinement.reference)
        }
        let formalRefinementCount = refinementProperties.count
        generatedRefinementProperties = spec.generatedRefinements.enumerated().map { ordinal, refinement in
            .init(id: .init(ordinal: statePropertyCount + temporalPropertyCount + formalRefinementCount + ordinal),
                declaration: .init(kind: .refinement, name: refinement.name, sourceOffset: nil),
                reference: refinement.reference)
        }
        procedures = spec.sourceAlgorithms.flatMap { algorithm in
            algorithm.model.procedures.enumerated().map { ordinal, procedure in
                .init(
                    id: .init(ordinal: ordinal),
                    algorithm: algorithm.model.name,
                    name: procedure.name,
                    sourceOffset: nil
                )
            }
        }
        self.controlLocations = controlLocations
        moduleInstances = spec.moduleInstances.enumerated().map {
            .init(
                id: .init(ordinal: $0.offset),
                namespace: $0.element.name,
                formalName: $0.element.name,
                moduleName: $0.element.module.name
            )
        }
    }

    func declarations(including actions: [CompiledDeclaration]) -> [CompiledDeclaration] {
        variables.map(\.declaration) + actions + properties.map(\.declaration)
    }

    func programCounterID() -> VariableID? {
        variables.first {
            $0.declaration.origin == .programCounter
        }?.id
    }

    mutating func resolvePropertyNames(
        reserving names: Set<String>, actionDeclarations: [CompiledDeclaration], directBehavior: Bool = false
    ) {
        if directBehavior, !names.contains("Spec"),
           generatedRefinementProperties.contains(where: { $0.declaration.name == "Spec" }) {
            let taken = names.union(declarations(including: actionDeclarations).map(\.name))
            specificationName = "SwiftTLABehavior"
            while taken.contains(specificationName) { specificationName += "_" }
        }
        let reserved = names.union(["Init", "Next", specificationName, "vars"])
        var used = reserved.union(properties.map(\.declaration.name))
        func resolve(_ property: CompiledPropertyLayout) -> CompiledPropertyLayout {
            let stem = tlaDeclarationStem(property.declaration.name)
            var name = stem
            if reserved.contains(name) || stem != property.declaration.name {
                var suffix = 2
                while !used.insert(name).inserted {
                    name = "\(stem)__\(suffix)"
                    suffix += 1
                }
            }
            return .init(id: property.id, declaration: property.declaration,
                reference: property.reference, formalName: name)
        }
        stateProperties = stateProperties.map(resolve)
        temporalProperties = temporalProperties.map(resolve)
        refinementProperties = refinementProperties.map(resolve)
        generatedRefinementProperties = generatedRefinementProperties.map(resolve)
    }

    mutating func bindPreferredStart(
        _ start: [(field: String, value: StateExpr)], folding: (StateExpr, String) throws -> CompiledValue
    ) throws {
        func failure(_ field: String, actual: String) -> CompilationDiagnostic {
            .init(code: .invalidFormalDeclaration, stage: .lowering, path: "variables.\(field).preferredStart",
                expected: "exactly one preferred value for each public State field",
                actual: actual, nextSafeAction: "Supply a complete preferred State with only its declared fields.")
        }

        var unbound = Dictionary(uniqueKeysWithValues: variables.filter(\.exposesPublicState).map {
            ($0.declaration.name, $0.id)
        })
        for (field, expression) in start {
            guard let id = unbound.removeValue(forKey: field) else {
                throw failure(field, actual: "a repeated or undeclared public State field")
            }
            variables[id.ordinal].preferredValue = try folding(expression, "variables.\(field).preferredStart")
        }
        if let missing = unbound.values.min(by: { $0.ordinal < $1.ordinal }) {
            throw failure(variables[missing.ordinal].declaration.name, actual: "no preferred value")
        }
        hasEmptyPreferredStart = start.isEmpty
    }

    mutating func resolveVariableNames(reserving names: Set<String>) {
        let reserved = names.union(["Init", "Next", "Spec"]).union(tlaPredefinedIdentifierNames)
        var used = reserved.union(variables.map(\.formalName))
        for index in variables.indices {
            let previousName = variables[index].formalName
            let stem = tlaDeclarationStem(previousName)
            var name = stem
            if reserved.contains(name) || stem != previousName {
                var suffix = 2
                while !used.insert(name).inserted {
                    name = "\(stem)__\(suffix)"
                    suffix += 1
                }
            }
            variables[index].formalName = name
        }
    }

    func procedureStackID() -> VariableID? {
        variables.first {
            $0.declaration.origin == .procedureStack
        }?.id
    }

    mutating func resolveModuleInstanceNames(reserving names: Set<String>, avoiding occupied: inout Set<String>) {
        moduleInstances = moduleInstances.map { instance in
            let stem = tlaDeclarationStem(instance.namespace)
            let name = names.contains(instance.namespace) || stem != instance.namespace
                ? StateExpr.freshBoundName(stem, avoiding: occupied) : instance.namespace
            occupied.insert(name)
            return .init(id: instance.id, namespace: instance.namespace, formalName: name,
                moduleName: instance.moduleName)
        }
    }

    func moduleInstanceID(named namespace: String) -> ModuleInstanceID? {
        moduleInstances.first { $0.namespace == namespace }?.id
    }

    func procedure(_ id: ProcedureID) -> CompiledProcedureLayout? {
        guard procedures.indices.contains(id.ordinal) else { return nil }
        return procedures[id.ordinal]
    }

    func controlLocation(_ id: ControlLocationID) -> CompiledControlLocation? {
        controlLocations.first { $0.id == id }
    }

    func canonicalEncoding(actions: SourceActionDeclarations) -> String {
        let declarationEncoding = declarations(including: actions.entries.map(\.declaration)).enumerated().map { ordinal, declaration in
            let kind = declaration.kind.rawValue
            let name = declaration.name
            let origin: String
            switch declaration.origin {
            case .source: origin = "source"
            case .compiler: origin = "compiler"
            case .programCounter: origin = "programCounter"
            case .procedureStack: origin = "procedureStack"
            }
            return "\(ordinal):\(kind.utf8.count):\(kind)\(name.utf8.count):\(name)\(origin.utf8.count):\(origin)"
        }.joined(separator: "|")
        let controlEncoding = controlLocations.map { label in
            let owner = label.owner.canonicalEncoding
            return "\(label.id.ordinal):\(owner.utf8.count):\(owner)\(label.sourceName.utf8.count):\(label.sourceName)\(label.renderedName.utf8.count):\(label.renderedName)\(label.formalName.utf8.count):\(label.formalName)"
        }.joined(separator: "|")
        let actionEncoding = actions.entries.map { action in
            "\(action.id.ordinal):\(action.renderedName.utf8.count):\(action.renderedName):\(action.source.isTermination)"
        }.joined(separator: "|")
        let procedureEncoding = procedures.map { procedure in
            "\(procedure.algorithm.utf8.count):\(procedure.algorithm)\(procedure.name.utf8.count):\(procedure.name)"
        }.joined(separator: "|")
        let instanceEncoding = moduleInstances.map {
            "\($0.id.ordinal):\($0.namespace.utf8.count):\($0.namespace)\($0.moduleName.utf8.count):\($0.moduleName)"
        }.joined(separator: "|")
        return "declarations[\(declarationEncoding)]actions[\(actionEncoding)]procedures[\(procedureEncoding)]controls[\(controlEncoding)]instances[\(instanceEncoding)]"
    }

    private static func controlLocations(
        in algorithms: [Algorithm],
        actions: [NamedAction],
        hasProgramCounter: Bool
    ) -> [CompiledControlLocation] {
        var labels: [CompiledControlLocation] = []

        func append(
            _ steps: [AlgorithmStepModel],
            owner: ControlOwner,
            renderedName: (AlgorithmStepModel) -> String
        ) {
            for step in steps {
                labels.append(
                    .init(
                        id: .init(ordinal: labels.count),
                        owner: owner,
                        sourceName: step.label.name,
                        renderedName: renderedName(step),
                        formalName: step.label.name
                    )
                )
            }
        }

        for algorithm in algorithms {
            let model = algorithm.model
            append(
                model.sequentialSteps,
                owner: .sequential(algorithm: model.name),
                renderedName: { $0.label.name }
            )
            for (ordinal, process) in model.processes.enumerated() {
                append(
                    process.steps,
                    owner: .process(
                        algorithm: model.name,
                        ordinal: ordinal,
                        typeName: process.typeName
                    ),
                    renderedName: { $0.label.name }
                )
            }
            for procedure in model.procedures {
                append(
                    procedure.steps,
                    owner: .procedure(algorithm: model.name, name: procedure.name),
                    renderedName: { "procedure.\(procedure.name).\($0.label.name)" }
                )
            }
            if model.sequentialSteps.isEmpty == false || model.processes.isEmpty == false {
                labels.append(
                    .init(
                        id: .init(ordinal: labels.count),
                        owner: .generated(algorithm: model.name, purpose: CompilerControlSymbol.done.rawValue),
                        sourceName: CompilerControlSymbol.done.rawValue,
                        renderedName: CompilerControlSymbol.done.rawValue,
                        formalName: CompilerControlSymbol.done.rawValue
                    )
                )
            }
        }
        let knownActionNames = Set(labels.flatMap { [$0.sourceName, $0.renderedName] })
        for action in actions where !action.isTermination && knownActionNames.contains(action.name) == false {
            labels.append(
                .init(
                    id: .init(ordinal: labels.count),
                    owner: .generated(algorithm: algorithms.first?.model.name ?? "", purpose: action.name),
                    sourceName: action.name,
                    renderedName: action.name,
                    formalName: action.name
                )
            )
        }
        if hasProgramCounter, labels.contains(where: { $0.sourceName == CompilerControlSymbol.done.rawValue }) == false {
            labels.append(
                .init(
                    id: .init(ordinal: labels.count),
                    owner: .generated(algorithm: algorithms.first?.model.name ?? "", purpose: CompilerControlSymbol.done.rawValue),
                    sourceName: CompilerControlSymbol.done.rawValue,
                    renderedName: CompilerControlSymbol.done.rawValue,
                    formalName: CompilerControlSymbol.done.rawValue
                )
            )
        }
        let counts = Dictionary(grouping: labels, by: \.sourceName).mapValues(\.count)
        var used = Set(labels.map(\.sourceName))
        for index in labels.indices {
            let source = labels[index].sourceName
            // A PlusCal label also becomes an operator name in the translated module.
            guard counts[source, default: 0] > 1 || tlaDeclarationStem(source) != source else { continue }
            var name = "__pcal_location_\(index)"
            while !used.insert(name).inserted { name += "_" }
            labels[index].formalName = name
        }
        return labels
    }

}

struct CompiledBindingTable: Sendable {
    let binders: [BinderID: String]
    let operatorNames: [OperatorID: String]
    let sourceOperators: [String: OperatorID]

    init(
        operatorNames: [OperatorID: String] = [:],
        binders: [BinderID: String] = [:],
        sourceOperators: [String: OperatorID] = [:]
    ) {
        self.binders = binders
        self.operatorNames = operatorNames
        self.sourceOperators = sourceOperators
    }

    func binderName(_ id: BinderID) -> String? { binders[id] }

    func operatorName(_ id: OperatorID) -> String? { operatorNames[id] }
}
