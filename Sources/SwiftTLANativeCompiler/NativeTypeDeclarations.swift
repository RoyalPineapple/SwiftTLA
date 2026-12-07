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

    static func usesPublicTuple(_ type: CompiledValueType) -> Bool {
        guard case .tuple(let elements) = type, elements.declaration == nil, [2, 3, 5].contains(elements.count) else { return false }
        return elements.allSatisfy(supportsPublicValueType)
    }

    private static func containsNominal(_ type: CompiledValueType) -> Bool {
        var pending = [type]
        while let value = pending.popLast() {
            if value.tupleDeclaration != nil { return true }
            switch value {
            case .named, .nominalRecord: return true
            default: pending.append(contentsOf: value.components)
            }
        }
        return false
    }

    static func supportsPublicValueType(_ type: CompiledValueType) -> Bool {
        switch type {
        case .int, .bool, .string, .named: return true
        case .nominalRecord(_, let fields):
            var pending = fields.map(\.type)
            while let field = pending.popLast() {
                if field == .string { return false }
                pending.append(contentsOf: field.components)
            }
            return fields.allSatisfy { supportsPublicValueType($0.type) }
        case .oneOf(let first, let second):
            return supportsPublicValueType(first) && supportsPublicValueType(second)
        case .dictionary(let key, let value):
            return !containsNominal(key) && supportsPublicValueType(key) && supportsPublicValueType(value)
        case .set(let element):
            return !containsNominal(element) && supportsPublicValueType(element)
        case .array(let element): return supportsPublicValueType(element)
        case .tuple(let layout) where layout.declaration != nil:
            return layout.allSatisfy { field in
                field == .string || (supportsPublicValueType(field) &&
                    (field.tupleDeclaration != nil || !field.componentsRecursivelyContainString))
            }
        case .tuple: return usesPublicTuple(type)
        default: return false
        }
    }

    /// Native storage must agree with the declared collection identity even inside a record.
    static func recordsUsingFormalCollections(in metadata: SourceTypeMetadata, resolver: SourceTypeResolver) -> Set<CompiledValueType> {
        let domainNames = Set(metadata.enums.filter(\.ownsSetIdentity).map(\.typeName))
        func matches(_ type: CompiledValueType, _ syntax: TypeSyntax) -> Bool {
            switch type {
            case .string:
                return syntax.trimmedDescription == "FormalString"
            case .set(.named(let name)):
                return domainNames.contains(name) && syntax.as(IdentifierTypeSyntax.self)?.name.text == "FormalSet"
            case .array(let element):
                guard let array = syntax.as(ArrayTypeSyntax.self) else { return false }
                return matches(element, array.element)
            case .dictionary(let key, let value):
                if case .named(let name) = key {
                    guard domainNames.contains(name), let declared = syntax.as(IdentifierTypeSyntax.self),
                          declared.name.text == "FormalDictionary", let arguments = declared.genericArgumentClause?.arguments,
                          arguments.count == 2, let element = arguments.last?.argument.as(TypeSyntax.self) else { return false }
                    return matches(value, element)
                }
                guard !containsNominal(key), let map = syntax.as(DictionaryTypeSyntax.self) else { return false }
                return matches(key, map.key) && matches(value, map.value)
            default:
                guard supportsPublicValueType(type) else { return false }
                var components = type.components
                while let component = components.popLast() {
                    if component == .string { return false }
                    components.append(contentsOf: component.components)
                }
                return true
            }
        }
        var result: Set<CompiledValueType> = []
        for (name, declaration) in metadata.structs {
            let properties = declaration.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            let bindings = properties.flatMap(\.bindings)
            guard bindings.contains(where: { $0.typeAnnotation?.type.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == "FormalSet" || $0.text == "FormalDictionary" }) == true }),
                  let type = try? resolver.resolve(name), case .nominalRecord(_, let fields) = type,
                  !supportsPublicValueType(type) else { continue }
            let fits = fields.allSatisfy { field in
                guard let binding = bindings.first(where: { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == field.name }),
                      let syntax = binding.typeAnnotation?.type else { return false }
                return matches(field.type, syntax)
            }
            if fits { result.insert(type) }
        }
        return result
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
            pending.append(contentsOf: program.behavior.validationScenarios.flatMap { $0.bindings.values })
            pending.append(contentsOf: program.behavior.validationViews.map(\.expression))
            pending.append(contentsOf: program.behavior.actions.flatMap { $0.bindings.map(\.domain) })
            pending.append(contentsOf: program.behavior.temporalProperties.flatMap { $0.expression.predicates.map(\.expression) })
            pending.append(contentsOf: program.behavior.temporalProperties.flatMap { $0.bindings.map(\.domain) })
            pending.append(contentsOf: program.behavior.fairness.compactMap(\.projection))
            pending.append(contentsOf: program.refinements.flatMap { $0.variableMappings.map(\.expression) })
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
            var expressions: Set<CompiledExpression> = []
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
        self.init(types: types, literals: values, namedDomains: program.enums.domains, authoredRecords: model.authoredStorageRecords)
    }

    init(types: [CompiledValueType], literals: [CompiledValue], namedDomains: [String: Set<CompiledValue>], authoredRecords: Set<CompiledValueType> = []) {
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
        while let type = pending.popLast() {
            guard visited.insert(type).inserted else { continue }
            switch type {
            case .set(let element) where Self.containsNominal(element):
                registerIdentity(element)
            case .dictionary(let key, let value) where Self.containsNominal(key):
                registerIdentity(key)
                registerIdentity(value)
            case .tuple where type.tupleDeclaration != nil: break
            case .nominalRecord:
                nominalRecords.append(type)
                if !Self.supportsPublicValueType(type) && !authoredRecords.contains(type) {
                    names[type] = "NativeRecord\(records.count)"
                    records.append(type)
                }
            case .tuple where Self.usesPublicTuple(type): break
            case .record, .tuple:
                names[type] = "NativeRecord\(records.count)"
                records.append(type)
            case .oneOf where !Self.supportsPublicValueType(type), .union:
                names[type] = "NativeUnion\(unions.count)"
                unions.append(type)
            case .finite(let members):
                names[type] = "NativeValue\(finiteValues.count)"
                finiteValues.append(members)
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
