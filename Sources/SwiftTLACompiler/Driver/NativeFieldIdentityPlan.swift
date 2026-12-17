import SwiftTLA

/// An independent expectation from the accepted source block, with field roots bound to the returned layout.
struct NativeFieldIdentityPlan: Sendable {
    typealias CollectionMutation = FieldIdentitySourceAction.CollectionMutation

    enum Origin: Hashable, Sendable {
        case entry(VariableID)
        case parameter(BinderID)
        case write(VariableID, Int)
    }

    indirect enum Value: Equatable, Sendable {
        case integer(Int)
        case boolean(Bool)
        case read(Origin)
        case add(Value, Value)
        case subtract(Value, Value)
        case multiply(Value, Value)
        case quotient(Value, Value)
        case remainder(Value, Value)
        case negate(Value)
        case equal(Value, Value)
        case notEqual(Value, Value)
        case lessThan(Value, Value)
        case lessOrEqual(Value, Value)
        case greaterThan(Value, Value)
        case greaterOrEqual(Value, Value)
        case not(Value)
        case and(Value, Value)
        case or(Value, Value)
        case insert(Value, Value)
        case remove(Value, Value)
        case append(Value, Value)

        var mutation: (operation: CollectionMutation, collection: Value, member: Value)? {
            switch self {
            case .insert(let collection, let member): (.insert, collection, member)
            case .remove(let collection, let member): (.remove, collection, member)
            case .append(let collection, let member): (.append, collection, member)
            default: nil
            }
        }

        var children: [Value] {
            switch self {
            case .integer, .boolean, .read: []
            case .negate(let operand), .not(let operand): [operand]
            case .add(let lhs, let rhs), .subtract(let lhs, let rhs), .multiply(let lhs, let rhs),
                 .quotient(let lhs, let rhs), .remainder(let lhs, let rhs), .equal(let lhs, let rhs),
                 .notEqual(let lhs, let rhs), .lessThan(let lhs, let rhs), .lessOrEqual(let lhs, let rhs),
                 .greaterThan(let lhs, let rhs), .greaterOrEqual(let lhs, let rhs), .and(let lhs, let rhs), .or(let lhs, let rhs),
                 .insert(let lhs, let rhs), .remove(let lhs, let rhs), .append(let lhs, let rhs):
                [lhs, rhs]
            }
        }
    }

    struct Parameter: Sendable {
        let source: FieldIdentitySourceAction.Parameter
        let binder: BinderID
        let type: CompiledValueType
        let local: String

        func site(in action: ActionID) -> String { "_FieldArgument\(action.ordinal)_0" }
    }

    struct Write: Sendable {
        let ordinal: Int
        let target: VariableID
        let value: Value
        let offset: Int
        let length: Int
        let path: [Int]
    }

    enum Row: Sendable {
        case `require`(Value)
        case write(Write)
    }

    let rows: [Row]
    let parameter: Parameter?
    let markers: [VariableID: String]
    let fieldTypes: [VariableID: CompiledValueType]
    let terminal: [VariableID: Int]
    let hasDisabledExit: Bool
    let writeCount: Int
    /// Only values before a potentially failing write can appear in its history.
    let lastCheckedWrite: Int?

    let entryReads: Set<VariableID>
    let deferredCollectionWrites: [Int: CollectionMutation]

    private static func reads(in rows: [Row]) -> [Origin: Int] {
        var pending = rows.map { row in
            switch row {
            case .require(let value): value
            case .write(let write): write.value
            }
        }
        var reads: [Origin: Int] = [:]
        while let value = pending.popLast() {
            if case .read(let origin) = value { reads[origin, default: 0] += 1 }
            pending.append(contentsOf: value.children)
        }
        return reads
    }

    init?(
        source: FieldIdentitySourceAction,
        fields: [String: VariableID],
        markers: [VariableID: String],
        fieldTypes: [VariableID: CompiledValueType],
        parameter: Parameter? = nil
    ) {
        var latest: [VariableID: Int] = [:]
        var rows: [Row] = []
        var ordinal = 0
        var disabled = false

        func read(_ field: VariableID) -> Value {
            .read(latest[field].map { .write(field, $0) } ?? .entry(field))
        }

        func decode(_ expression: StateExpr, as type: CompiledValueType) -> Value? {
            func unary(_ operand: StateExpr, _ make: (Value) -> Value) -> Value? {
                decode(operand, as: type).map(make)
            }

            func binary(_ left: StateExpr, _ right: StateExpr, input: CompiledValueType,
                        _ make: (Value, Value) -> Value) -> Value? {
                guard let lhs = decode(left, as: input), let rhs = decode(right, as: input) else { return nil }
                return make(lhs, rhs)
            }

            switch (expression, type) {
            case (.value(.int(let value)), .int): return .integer(value)
            case (.value(.bool(let value)), .bool): return .boolean(value)
            case (.variable(let variable), _):
                if let parameter, parameter.source.name.utf8.elementsEqual(variable.utf8) {
                    return parameter.type == type ? .read(.parameter(parameter.binder)) : nil
                }
                guard let field = fields[variable], fieldTypes[field] == type else { return nil }
                return read(field)
            case (.add(let lhs, let rhs), .int): return binary(lhs, rhs, input: .int, Value.add)
            case (.subtract(let lhs, let rhs), .int): return binary(lhs, rhs, input: .int, Value.subtract)
            case (.multiply(let lhs, let rhs), .int): return binary(lhs, rhs, input: .int, Value.multiply)
            case (.swiftQuotient(let lhs, let rhs), .int): return binary(lhs, rhs, input: .int, Value.quotient)
            case (.swiftRemainder(let lhs, let rhs), .int): return binary(lhs, rhs, input: .int, Value.remainder)
            case (.negate(let operand), .int): return unary(operand, Value.negate)
            case (.lessThan(let lhs, let rhs), .bool): return binary(lhs, rhs, input: .int, Value.lessThan)
            case (.lessOrEqual(let lhs, let rhs), .bool): return binary(lhs, rhs, input: .int, Value.lessOrEqual)
            case (.greaterThan(let lhs, let rhs), .bool): return binary(lhs, rhs, input: .int, Value.greaterThan)
            case (.greaterOrEqual(let lhs, let rhs), .bool): return binary(lhs, rhs, input: .int, Value.greaterOrEqual)
            case (.equal(let lhs, let rhs), .bool):
                return binary(lhs, rhs, input: .int, Value.equal) ?? binary(lhs, rhs, input: .bool, Value.equal)
            case (.notEqual(let lhs, let rhs), .bool):
                return binary(lhs, rhs, input: .int, Value.notEqual) ?? binary(lhs, rhs, input: .bool, Value.notEqual)
            case (.not(let operand), .bool): return unary(operand, Value.not)
            case (.and(let lhs, let rhs), .bool): return binary(lhs, rhs, input: .bool, Value.and)
            case (.or(let lhs, let rhs), .bool): return binary(lhs, rhs, input: .bool, Value.or)
            default: return nil
            }
        }

        func decodeMutation(
            _ mutation: CollectionMutation, value: StateExpr, target: String, field: VariableID, type: CompiledValueType
        ) -> Value? {
            let item: StateExpr
            let element: CompiledValueType
            switch (mutation, value, type) {
            case (.insert, .union(.variable(let receiver), .setLiteral(let members)), .set(let memberType)),
                 (.remove, .setDifference(.variable(let receiver), .setLiteral(let members)), .set(let memberType)):
                guard receiver == target, members.count == 1, let member = members.first else { return nil }
                item = member
                element = memberType
            case (.append, .tupleAppend(.variable(let receiver), let member), .array(let memberType)):
                guard receiver == target else { return nil }
                item = member
                element = memberType
            default: return nil
            }
            guard let member = decode(item, as: element) else { return nil }
            let collection = read(field)
            switch mutation {
            case .insert: return .insert(collection, member)
            case .remove: return .remove(collection, member)
            case .append: return .append(collection, member)
            }
        }

        reachedRows: for row in source.rows {
            switch row.operation {
            case .guardValue(let expression):
                guard let value = decode(expression, as: .bool) else { return nil }
                rows.append(.require(value))
                // Frame completion retains this guard and its preceding evaluations, then discards the suffix.
                if case .value(.bool(false)) = expression {
                    disabled = true
                    break reachedRows
                }
            case .assignment(let target, let expression, let mutation):
                guard let field = fields[target], let type = fieldTypes[field] else { return nil }
                let value: Value?
                if let mutation {
                    value = decodeMutation(mutation, value: expression, target: target, field: field, type: type)
                } else {
                    value = decode(expression, as: type)
                }
                guard let value else { return nil }
                rows.append(.write(.init(ordinal: ordinal, target: field, value: value, offset: row.offset,
                    length: row.length, path: row.path)))
                latest[field] = ordinal
                ordinal += 1
            }
        }
        self.rows = rows
        self.parameter = parameter
        self.markers = markers
        self.fieldTypes = fieldTypes
        let terminalWrites = disabled ? [:] : latest
        terminal = terminalWrites
        hasDisabledExit = disabled
        writeCount = ordinal
        lastCheckedWrite = rows.reversed().lazy.compactMap { row -> Int? in
            guard case .write(let write) = row else { return nil }
            var pending = [write.value]
            while let value = pending.popLast() {
                switch value {
                case .add, .subtract, .multiply, .quotient, .remainder, .negate: return write.ordinal
                default: pending.append(contentsOf: value.children)
                }
            }
            return nil
        }.first
        let reads = Self.reads(in: rows)
        var deferred: [Int: CollectionMutation] = [:]
        var deferredEntries: Set<VariableID> = []
        for row in rows {
            guard case .write(let write) = row, let mutation = write.value.mutation,
                  case .read(.entry(let entry)) = mutation.collection, entry == write.target,
                  terminalWrites[entry] == write.ordinal, reads[.entry(entry)] == 1,
                  reads[.write(entry, write.ordinal)] == nil else { continue }
            deferred[write.ordinal] = mutation.operation
            deferredEntries.insert(entry)
        }
        deferredCollectionWrites = deferred
        entryReads = Set(reads.keys.compactMap { origin in
            guard case .entry(let field) = origin else { return nil }
            return field
        }).subtracting(deferredEntries)
    }
}

extension NativeFieldIdentityPlan {
    /// Field tokens bind only direct scalar storage and native collections of those scalars.
    static func resolve(
        program: IRProgram, surface: GeneratedSurface, api: GeneratedMachineAPI
    ) throws -> (plans: [ActionID: Self], projections: [FieldIdentityProjection]) {
        let source = surface.swiftStorageAssumptions
        let layout = program.layout.variables
        guard !surface.fieldIdentitySourceActions.isEmpty, surface.authoredHeader?.state == "State",
              program.layout.parameters.isEmpty, !layout.isEmpty,
              source.allSatisfy({ $0.role == .state }), layout.allSatisfy(\.exposesPublicState),
              layout.allSatisfy({ eligible(program.variableTypes[$0.id], authored: $0.authoredSwiftType) }) else { return ([:], []) }
        // The layout is assigned in source declaration order. A spelling check alone would miss a slot substitution.
        guard source.count == layout.count else { throw ResolvedSwiftAssumptions.missing("field sequence") }
        let projections = FieldIdentityProjection.catalog(source)
        var fields: [String: VariableID] = [:]
        var markers: [VariableID: String] = [:]
        for (index, variable) in layout.enumerated() {
            let declaration = source[index]
            guard variable.id.ordinal == index, variable.declaration.name.utf8.elementsEqual(declaration.name.utf8) else {
                throw ResolvedSwiftAssumptions.missing(declaration.name, offset: declaration.offset)
            }
            fields[declaration.name] = variable.id
            markers[variable.id] = projections[index].marker
        }
        var plans: [ActionID: Self] = [:]
        for action in surface.fieldIdentitySourceActions {
            // The one-parameter slice needs an unambiguous source read root.
            if let parameter = action.parameter, fields[parameter.name] != nil { continue }
            guard program.behavior.actions.indices.contains(action.ordinal) else {
                throw ResolvedSwiftAssumptions.missing(action.action, offset: action.offset)
            }
            let resolved = program.behavior.actions[action.ordinal]
            guard !resolved.isTermination,
                  resolved.declaration.name.utf8.elementsEqual(action.action.utf8) else {
                throw ResolvedSwiftAssumptions.missing(action.action, offset: action.offset)
            }
            let parameter = try action.parameter.map {
                try resolveParameter($0, of: action, id: resolved.id, program: program, api: api)
            }
            guard let plan = Self(source: action, fields: fields, markers: markers, fieldTypes: program.variableTypes,
                parameter: parameter) else { continue }
            plans[resolved.id] = plan
        }
        return (plans, plans.isEmpty ? [] : projections)
    }

    private static func resolveParameter(
        _ parameter: FieldIdentitySourceAction.Parameter, of source: FieldIdentitySourceAction, id: ActionID,
        program: IRProgram, api: GeneratedMachineAPI
    ) throws -> Parameter {
        let resolved = program[id]
        guard resolved.bindings.count == 1, let binding = resolved.bindings.first,
              binding.sourceName.utf8.elementsEqual(parameter.name.utf8),
              program.bindingTypes[binding.binder] == .int, let declaredName = program.binderNames[binding.binder],
              binding.domain.operation == .integerRange, binding.domain.resultType == .set(.int),
              binding.domain.children.count == 2,
              integerLiteral(binding.domain.children[0], matches: parameter.bounds.lowerBound),
              integerLiteral(binding.domain.children[1], matches: parameter.bounds.upperBound),
              let exposed = api.actions.first(where: { $0.compiledAction == id }),
              sameIdentifier(exposed.swiftIdentifier, source.swiftAction), exposed.bindings.count == 1,
              let argument = exposed.bindings.first, argument.isPublic,
              sameIdentifier(argument.swiftIdentifier, parameter.label) else {
            throw ResolvedSwiftAssumptions.missing(parameter.name, offset: parameter.offset)
        }
        return Parameter(source: parameter, binder: binding.binder, type: .int,
            local: "_\(declaredName)_\(binding.binder.ordinal)")
    }

    private static func integerLiteral(_ expression: IRExpr, matches authored: Int) -> Bool {
        expression.operation == .value(.integer(authored)) && expression.children.isEmpty && expression.resultType == .int
    }

    private static func sameIdentifier(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.filter { $0 != 96 }.elementsEqual(rhs.utf8.filter { $0 != 96 })
    }

    private static func eligible(_ type: CompiledValueType?, authored: AuthoredSwiftType?) -> Bool {
        switch (type, authored) {
        case (.int, _), (.bool, _), (.set(.int), .swiftSet(.int)), (.set(.bool), .swiftSet(.bool)),
             (.array(.int), .array(.int)), (.array(.bool), .array(.bool)):
            return true
        default: return false
        }
    }
}
