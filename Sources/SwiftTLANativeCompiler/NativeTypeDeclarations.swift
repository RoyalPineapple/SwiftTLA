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

    static func usesPublicTuple(_ type: CompiledValueType, authoredRecords: Set<CompiledValueType> = []) -> Bool {
        guard case .tuple(let elements) = type, [2, 3, 5].contains(elements.count) else { return false }
        return elements.allSatisfy { supportsPublicValueType($0, authoredRecords: authoredRecords) }
    }

    private static func containsNominal(_ type: CompiledValueType) -> Bool {
        var pending = [type]
        while let value = pending.popLast() {
            switch value {
            case .named, .nominalRecord: return true
            default: pending.append(contentsOf: value.components)
            }
        }
        return false
    }

    static func configurationNeedsProjection(_ type: CompiledValueType, written: TypeSyntax,
                                             aliases: [String: TypeSyntax]) -> Bool {
        let identifier = written.as(IdentifierTypeSyntax.self)
        let member = written.as(MemberTypeSyntax.self)
        if let name = identifier?.name.sourceIdentifierName, let alias = aliases[name] {
            return configurationNeedsProjection(type, written: alias, aliases: aliases)
        }
        let name = identifier?.name.sourceIdentifierName ?? member?.name.sourceIdentifierName
        let arguments = (identifier?.genericArgumentClause ?? member?.genericArgumentClause)?.arguments
            .compactMap { $0.argument.as(TypeSyntax.self) } ?? []
        func check(_ type: CompiledValueType, _ syntax: TypeSyntax) -> Bool {
            configurationNeedsProjection(type, written: syntax, aliases: aliases)
        }
        switch type {
        case .string:
            return name == "String"
        case .set(let element):
            guard arguments.count == 1 else { return false }
            let native = containsNominal(element) ? "FormalSet" : "Set"
            return name != native || check(element, arguments[0])
        case .array(let element):
            if let array = written.as(ArrayTypeSyntax.self) { return check(element, array.element) }
            guard arguments.count == 1 else { return false }
            return name != "Array" || check(element, arguments[0])
        case .dictionary(let key, let value):
            let formal = containsNominal(key)
            if let dictionary = written.as(DictionaryTypeSyntax.self) {
                return formal || check(key, dictionary.key) || check(value, dictionary.value)
            }
            guard arguments.count == 2 else { return true }
            return name != (formal ? "FormalDictionary" : "Dictionary")
                || check(key, arguments[0]) || check(value, arguments[1])
        case .tuple(let elements):
            return arguments.count == elements.count && zip(elements, arguments).contains { check($0, $1) }
        case .oneOf(let first, let second):
            return arguments.count == 2 && (check(first, arguments[0]) || check(second, arguments[1]))
        default:
            return false
        }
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

    /// Retain the authored record only when its fields match the native storage.
    static func recordsUsingFormalStorage(in metadata: SourceTypeMetadata, resolver: SourceTypeResolver,
                                          authoredStateTypes: [CompiledValueType])
        -> (records: Set<CompiledValueType>, swiftStringFields: [CompiledValueType: Set<String>],
            swiftSetFields: [CompiledValueType: Set<String>]) {
        var pending = authoredStateTypes
        var stateTypes: Set<CompiledValueType> = []
        while let type = pending.popLast() {
            if stateTypes.insert(type).inserted { pending.append(contentsOf: type.components) }
        }
        let domainNames = Set(metadata.enums.filter(\.ownsSetIdentity).map(\.typeName))
        let records = Dictionary(grouping: metadata.structs.values, by: SourceTypeResolver.qualifiedName(of:))
        var verified: [CompiledValueType: Bool] = [:]
        var swiftStringFields: [CompiledValueType: Set<String>] = [:]
        var swiftSetFields: [CompiledValueType: Set<String>] = [:]
        func usesSwiftString(_ syntax: TypeSyntax) -> Bool {
            if let identifier = syntax.as(IdentifierTypeSyntax.self)?.name.sourceIdentifierName {
                if let alias = metadata.aliases[identifier] { return usesSwiftString(alias) }
                return identifier == "String" && metadata.structs[identifier] == nil && !domainNames.contains(identifier)
            }
            return syntax.trimmedDescription == "Swift.String"
        }
        func usesSwiftSet(_ syntax: TypeSyntax) -> Bool {
            if let identifier = syntax.as(IdentifierTypeSyntax.self) {
                let name = identifier.name.sourceIdentifierName
                if identifier.genericArgumentClause == nil, let alias = metadata.aliases[name] {
                    // The resolver has already validated this alias chain.
                    return usesSwiftSet(alias)
                }
                return name == "Set" && identifier.genericArgumentClause?.arguments.count == 1
            }
            guard let member = syntax.as(MemberTypeSyntax.self) else { return false }
            return member.baseType.trimmedDescription == "Swift" && member.name.sourceIdentifierName == "Set"
                && member.genericArgumentClause?.arguments.count == 1
        }
        func recordMatches(_ type: CompiledValueType) -> Bool {
            if let result = verified[type] { return result }
            guard case .nominalRecord(let name, let fields) = type,
                  let record = records[name]?.first else { return false }
            let bindings = record.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
            verified[type] = false
            var rawStrings: Set<String> = []
            var rawSets: Set<String> = []
            let result = fields.allSatisfy { field in
                guard let binding = bindings.first(where: { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName == field.name }),
                      let syntax = binding.typeAnnotation?.type else { return false }
                if stateTypes.contains(type), field.type == .string, usesSwiftString(syntax) {
                    rawStrings.insert(field.name)
                    return true
                }
                if stateTypes.contains(type), case .set(.named(let name)) = field.type,
                   domainNames.contains(name), usesSwiftSet(syntax) {
                    rawSets.insert(field.name)
                    return true
                }
                return matches(field.type, syntax)
            }
            if result && !rawStrings.isEmpty { swiftStringFields[type] = rawStrings }
            if result && !rawSets.isEmpty { swiftSetFields[type] = rawSets }
            verified[type] = result
            return result
        }
        func matches(_ type: CompiledValueType, _ syntax: TypeSyntax) -> Bool {
            let identifier = syntax.as(IdentifierTypeSyntax.self)
            if let name = identifier?.name.text, let alias = metadata.aliases[name] {
                // SourceTypeResolver has already checked this alias chain for cycles.
                return matches(type, alias)
            }
            let arguments = identifier?.genericArgumentClause?.arguments.compactMap { $0.argument.as(TypeSyntax.self) } ?? []
            switch type {
            case .string: return identifier?.name.text == "FormalString"
            case .nominalRecord: return supportsPublicValueType(type) || recordMatches(type)
            case .oneOf(let first, let second):
                return identifier?.name.text == "OneOf" && arguments.count == 2 &&
                    matches(first, arguments[0]) && matches(second, arguments[1])
            case .array(let element):
                guard let item = syntax.as(ArrayTypeSyntax.self)?.element ?? arguments.first else { return false }
                return matches(element, item)
            case .set(let element):
                guard arguments.count == 1 else { return false }
                if case .named(let name) = element, !domainNames.contains(name) { return false }
                let storage = containsNominal(element) ? "FormalSet" : "Set"
                return identifier?.name.text == storage && matches(element, arguments[0])
            case .dictionary(let key, let value):
                if let map = syntax.as(DictionaryTypeSyntax.self) {
                    return !containsNominal(key) && matches(key, map.key) && matches(value, map.value)
                }
                if case .named(let name) = key, !domainNames.contains(name) { return false }
                let storage = containsNominal(key) ? "FormalDictionary" : "Dictionary"
                return identifier?.name.text == storage && arguments.count == 2 &&
                    matches(key, arguments[0]) && matches(value, arguments[1])
            default: return supportsPublicValueType(type) && !type.componentsRecursivelyContainString
            }
        }
        for name in metadata.structs.keys {
            if let type = try? resolver.resolve(name), !supportsPublicValueType(type) { _ = recordMatches(type) }
        }
        return (Set(verified.compactMap { $0.value ? $0.key : nil }), swiftStringFields, swiftSetFields)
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
            case .nominalRecord:
                nominalRecords.append(type)
                if !Self.supportsPublicValueType(type) && !authoredRecords.contains(type) {
                    names[type] = "NativeRecord\(records.count)"
                    records.append(type)
                }
            case .tuple where Self.usesPublicTuple(type, authoredRecords: authoredRecords): break
            case .record, .tuple:
                names[type] = "NativeRecord\(records.count)"
                records.append(type)
            case .oneOf where !Self.supportsPublicValueType(type, authoredRecords: authoredRecords), .union:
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
