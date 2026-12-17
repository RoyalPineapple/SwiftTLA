import SwiftTLA
import SwiftSyntax
import SwiftTLACompilerSupport

/// Generated nominal types, including nested fields, resolved before Swift emission.
package struct NativeTypeDeclarations: Sendable {
    let names: [CompiledValueType: String]
    let records: [CompiledValueType]
    package let nominalRecords: [CompiledValueType]
    let identityElements: [CompiledValueType]
    package let enumNames: Set<String>
    let unions: [CompiledValueType]
    let finiteValues: [[CompiledValue]]
    let modelValueCases: [String: String]
    private let swiftCollections: Set<CompiledValueType>
    private let formalCollections: Set<CompiledValueType>
    /// Integer-keyed function types computed as the author's `ZeroBasedSequence`.
    let zeroBasedCollections: Set<CompiledValueType>

    /// Generated code computes with the set or dictionary `type` as a `FormalSet` or `FormalDictionary`, whose
    /// members compare by their declared identity, rather than as a Swift `Set` or `Dictionary`.
    func usesFormalIdentity(_ type: CompiledValueType) -> Bool {
        Self.usesFormalIdentity(type, swift: swiftCollections, formal: formalCollections, zeroBased: zeroBasedCollections)
    }

    private static func usesFormalIdentity(_ type: CompiledValueType, swift: Set<CompiledValueType>,
                                           formal: Set<CompiledValueType>, zeroBased: Set<CompiledValueType> = []) -> Bool {
        // The machine computes with Swift collections; only a collection the author spelled as a formal
        // collection keeps formal identity. Every model type's Swift equality is its formal equality
        // (MacroCompilation rejects any that is not), so a Swift Set or Dictionary of it is sound.
        formal.contains(type)
    }

    static func usesPublicTuple(_ type: CompiledValueType, authoredRecords: Set<CompiledValueType> = []) -> Bool {
        guard case .tuple(let elements) = type, (2...5).contains(elements.count) else { return false }
        return elements.allSatisfy { storesAsLibraryValue($0, authoredRecords: authoredRecords) }
    }

    /// A member of a library tuple: a value whose Swift type is an authored type or a library collection of such values.
    private static func storesAsLibraryValue(_ type: CompiledValueType, authoredRecords: Set<CompiledValueType>) -> Bool {
        switch type {
        case .set(let element), .array(let element): return storesAsLibraryValue(element, authoredRecords: authoredRecords)
        case .dictionary(let key, let value):
            return storesAsLibraryValue(key, authoredRecords: authoredRecords) && storesAsLibraryValue(value, authoredRecords: authoredRecords)
        default: return supportsPublicValueType(type, authoredRecords: authoredRecords)
        }
    }

    /// `Record_<fields>` for a record and `Tuple<count>` for a tuple, from its field names, with every character
    /// that is not a Swift identifier character replaced.
    private static func shapeName(_ type: CompiledValueType) -> String {
        let parts: [String]
        switch type {
        case .record(let fields): parts = ["Record"] + fields.map(\.name)
        case .tuple(let elements): parts = ["Tuple\(elements.count)"]
        default: parts = ["Value"]
        }
        return String(parts.joined(separator: "_").map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })
    }

    static func containsNominal(_ type: CompiledValueType) -> Bool {
        var pending = [type]
        while let value = pending.popLast() {
            switch value {
            case .named, .nominalRecord: return true
            default: pending.append(contentsOf: value.components)
            }
        }
        return false
    }

    static func supportsPublicValueType(_ type: CompiledValueType, authoredRecords: Set<CompiledValueType> = []) -> Bool {
        if authoredRecords.contains(type) { return true }
        switch type {
        case .int, .bool, .string, .named: return true
        case .nominalRecord(_, let fields):
            var pending = fields.map(\.type)
            while let field = pending.popLast() {
                if field == .string { return false }
                pending.append(contentsOf: field.components)
            }
            return fields.allSatisfy { supportsPublicValueType($0.type, authoredRecords: authoredRecords) }
        case .oneOf(let first, let second):
            return supportsPublicValueType(first, authoredRecords: authoredRecords) && supportsPublicValueType(second, authoredRecords: authoredRecords)
        case .dictionary(let key, let value):
            return !containsNominal(key) && supportsPublicValueType(key, authoredRecords: authoredRecords) && supportsPublicValueType(value, authoredRecords: authoredRecords)
        case .set(let element):
            return !containsNominal(element) && supportsPublicValueType(element, authoredRecords: authoredRecords)
        case .array(let element): return supportsPublicValueType(element, authoredRecords: authoredRecords)
        case .tuple: return usesPublicTuple(type, authoredRecords: authoredRecords)
        default: return false
        }
    }

    package init(model: MacroCompilation) {
        let program = model.program
        var types: [CompiledValueType] = []
        var values: [CompiledValue] = []
        var pendingPrograms = [program]
        var visited: Set<CompilationIdentity> = []
        while let program = pendingPrograms.popLast() {
            guard visited.insert(program.identity).inserted else { continue }
            let variableTypes = program.variableTypes.sorted { $0.key.ordinal < $1.key.ordinal }.map(\.value)
            let bindingTypes = program.bindingTypes.sorted { $0.key.ordinal < $1.key.ordinal }.map(\.value)
            var pending = program.behavior.initializations.map { initialization in
                switch initialization.initialization {
                case .value(let expression), .memberOf(let expression): expression
                }
            }
            pending.append(contentsOf: program.layout.parameters.compactMap { program.behavior.parameterDomains[$0.binder] })
            pending.append(contentsOf: program.layout.checkingRegisters.compactMap {
                program.behavior.checkingRegisterInitializations[$0.id]
            })
            pending.append(contentsOf: program.behavior.validationScenarios.flatMap {
                $0.bindings.sorted { $0.key.ordinal < $1.key.ordinal }.map(\.value)
            })
            pending.append(contentsOf: program.behavior.validationViews.map(\.expression))
            pending.append(contentsOf: program.behavior.namedPostconditions.map(\.expression))
            pending.append(contentsOf: program.behavior.actions.flatMap { $0.bindings.map(\.domain) })
            pending.append(contentsOf: program.behavior.temporalProperties.flatMap { $0.expression.predicates.map(\.expression) })
            pending.append(contentsOf: program.behavior.temporalProperties.flatMap { $0.bindings.map(\.domain) })
            pending.append(contentsOf: program.behavior.fairness.compactMap(\.projection))
            pending.append(contentsOf: program.refinements.flatMap { $0.variableMappings.map(\.query.expression) })
            pending.append(contentsOf: program.generatedRefinements.flatMap {
                ($0.parameters + $0.state).map { $0.value.expression }
            })
            pending.append(contentsOf: program.behavior.invariants.map { $0.predicate.expression })
            pending.append(contentsOf: program.behavior.reachabilityProperties.map { $0.predicate.expression })
            pending.append(contentsOf: [program.behavior.constraint, program.behavior.actionConstraint, program.behavior.assume].compactMap { $0?.expression })
            var actions = program.behavior.actions.map(\.body)
            while let action = actions.popLast() {
                switch action {
                case .assign(_, let value), .guard_(let value): pending.append(value)
                case .unchanged: break
                case .existsAction(_, let domain, let body), .define(_, let domain, let body):
                    pending.append(domain)
                    actions.append(body)
                case .ifElse(let condition, let yes, let no):
                    pending.append(condition)
                    actions.append(contentsOf: [yes, no])
                case .and(let lhs, let rhs), .or(let lhs, let rhs): actions.append(contentsOf: [lhs, rhs])
                }
            }
            var expressions: Set<IRExpr> = []
            var functions: Set<ResolvedFunctionID> = []
            types += variableTypes + bindingTypes
            types += program.checkingRegisterTypes.sorted { $0.key.ordinal < $1.key.ordinal }.map(\.value)
            while let expression = pending.popLast() {
                guard expressions.insert(expression).inserted else { continue }
                types.append(expression.resultType)
                if case .value(let value) = expression.operation { values.append(value) }
                pending.append(contentsOf: expression.children)
                if case .call(let id) = expression.operation, functions.insert(id).inserted {
                    let function = program[id]
                    pending.append(function.body)
                    if let guardExpression = function.domainGuard { pending.append(guardExpression) }
                }
            }
            for id in functions.sorted(by: { $0.ordinal < $1.ordinal }) {
                let function = program[id]
                types += function.parameters.map(\.type) + [function.resultType]
            }
            pendingPrograms.append(contentsOf: program.refinements.map(\.abstract))
        }
        self.init(types: types, literals: values, namedDomains: program.enums.domains, variants: program.enums.variants,
                  authoredRecords: model.authoredStorageRecords,
                  swiftCollections: model.swiftCollections, formalCollections: model.formalCollections,
                  zeroBasedCollections: model.zeroBasedCollections)
    }

    init(types: [CompiledValueType], literals: [CompiledValue], namedDomains: [String: Set<CompiledValue>],
         variants: [String: CompiledVariantType] = [:], authoredRecords: Set<CompiledValueType> = [],
         swiftCollections: Set<CompiledValueType> = [], formalCollections: Set<CompiledValueType> = [],
         zeroBasedCollections: Set<CompiledValueType> = []) {
        self.swiftCollections = swiftCollections
        self.formalCollections = formalCollections
        self.zeroBasedCollections = zeroBasedCollections
        var names: [CompiledValueType: String] = [:]
        var records: [CompiledValueType] = []
        var nominalRecords: [CompiledValueType] = []
        var identityElements: [CompiledValueType] = []
        func registerIdentity(_ type: CompiledValueType) {
            if !identityElements.contains(type) { identityElements.append(type) }
        }
        var unions: [CompiledValueType] = []
        var finiteValues: [[CompiledValue]] = []
        var visited: Set<CompiledValueType> = []
        var pending = Array(types.reversed())
        // The authored record of each field shape; the first by name when two share one, so the choice is stable.
        var authoredShapes: [[CompiledFieldType]: String] = [:]
        for case .nominalRecord(let name, let fields) in authoredRecords.sorted(by: { "\($0)" < "\($1)" })
            where authoredShapes[fields] == nil {
            authoredShapes[fields] = name
        }
        func formal(_ type: CompiledValueType) -> Bool {
            Self.usesFormalIdentity(type, swift: swiftCollections, formal: formalCollections, zeroBased: zeroBasedCollections)
        }
        while let type = pending.popLast() {
            guard visited.insert(type).inserted else { continue }
            switch type {
            case .set(let element) where formal(type):
                registerIdentity(element)
            case .dictionary(let key, let value) where formal(type):
                registerIdentity(key)
                registerIdentity(value)
            case .nominalRecord:
                // The author's struct is the only storage of an authored record.
                nominalRecords.append(type)
            case .tuple where Self.usesPublicTuple(type, authoredRecords: authoredRecords): break
            case .record(let fields) where authoredShapes[fields] != nil:
                // A record view of an authored record, such as `.assuming(Expected.self)`, is that record.
                names[type] = authoredShapes[fields]
            case .record, .tuple:
                // A record no author wrote a type for, such as a PlusCal procedure frame or a ZSequences rotation,
                // gets one struct named for its shape. Nothing else stores it.
                var name = Self.shapeName(type)
                if names.values.contains(name) { name += "_\(records.count)" }
                names[type] = name
                records.append(type)
            case .oneOf where !Self.supportsPublicValueType(type, authoredRecords: authoredRecords), .union:
                names[type] = "NativeUnion\(unions.count)"
                unions.append(type)
            case .finite(let members):
                names[type] = "NativeValue\(finiteValues.count)"
                finiteValues.append(members)
            case .named(let name):
                // An enum with payloads holds its payload types, and through them, perhaps, itself.
                pending.append(contentsOf: (variants[name]?.cases.flatMap(\.payload) ?? []).reversed())
            default: break
            }
            pending.append(contentsOf: type.components.reversed())
        }
        var modelValues: Set<String> = []
        if visited.contains(.modelValue) {
            var values = literals + finiteValues.flatMap { $0 }
            for case .named(let name) in visited {
                values.append(contentsOf: namedDomains[name] ?? [])
            }
            modelValues = CompiledValue.modelValueNames(in: values)
        }
        let values = modelValues.sorted()
        let caseNames = GeneratedMachineAPI.generatedIdentifiers(values, fallback: "modelValue")
        modelValueCases = Dictionary(uniqueKeysWithValues: zip(values, caseNames))
        self.names = names
        self.records = records
        self.nominalRecords = nominalRecords
        self.identityElements = identityElements
        self.enumNames = Set(visited.compactMap {
            if case .named(let name) = $0 { return name.hasSuffix("?") ? String(name.dropLast()) : name }
            return nil
        })
        self.unions = unions
        self.finiteValues = finiteValues
    }
}
