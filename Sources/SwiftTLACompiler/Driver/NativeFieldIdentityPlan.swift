import SwiftTLA

/// An independent expectation from the accepted source block, with field roots bound to the returned layout.
struct NativeFieldIdentityPlan: Sendable {
    enum Origin: Hashable, Sendable {
        case entry(VariableID)
        case write(VariableID, Int)
    }

    indirect enum Value: Equatable, Sendable {
        case integer(Int)
        case boolean(Bool)
        case read(Origin)
        case add(Value, Value)
        case lessThan(Value, Value)
        case insert(Value, Value)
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
    let markers: [VariableID: String]
    let terminal: [VariableID: Int]

    let entryReads: Set<VariableID>
    let deferredSetWrites: Set<Int>

    private static func reads(in rows: [Row]) -> [Origin: Int] {
        var pending = rows.map { row in
            switch row {
            case .require(let value): value
            case .write(let write): write.value
            }
        }
        var reads: [Origin: Int] = [:]
        while let value = pending.popLast() {
            switch value {
            case .read(let origin): reads[origin, default: 0] += 1
            case .add(let lhs, let rhs), .lessThan(let lhs, let rhs), .insert(let lhs, let rhs):
                pending.append(lhs)
                pending.append(rhs)
            case .integer, .boolean: break
            }
        }
        return reads
    }

    init?(source: FieldIdentitySourceAction, fields: [String: VariableID], markers: [VariableID: String]) {
        var latest: [VariableID: Int] = [:]
        var rows: [Row] = []
        var ordinal = 0
        func decode(_ expression: StateExpr) -> Value? {
            switch expression {
            case .value(.int(let value)): return .integer(value)
            case .value(.bool(let value)): return .boolean(value)
            case .variable(let variable):
                guard let id = fields[variable] else { return nil }
                return .read(latest[id].map { .write(id, $0) } ?? .entry(id))
            case .add(let lhs, let rhs):
                guard let lhs = decode(lhs), let rhs = decode(rhs) else { return nil }
                return .add(lhs, rhs)
            case .lessThan(let lhs, let rhs):
                guard let lhs = decode(lhs), let rhs = decode(rhs) else { return nil }
                return .lessThan(lhs, rhs)
            default: return nil
            }
        }
        for row in source.rows {
            switch row.operation {
            case .guardValue(let expression):
                guard let value = decode(expression) else { return nil }
                rows.append(.require(value))
            case .assignment(let target, let expression, let insertsMember):
                guard let field = fields[target] else { return nil }
                let value: Value
                if insertsMember {
                    guard case .union(.variable(let receiver), .setLiteral(let members)) = expression,
                          receiver == target, members.count == 1, let element = members.first,
                          let collection = decode(.variable(receiver)), let member = decode(element) else { return nil }
                    value = .insert(collection, member)
                } else {
                    guard let rhs = decode(expression) else { return nil }
                    value = rhs
                }
                rows.append(.write(.init(ordinal: ordinal, target: field, value: value, offset: row.offset,
                    length: row.length, path: row.path)))
                latest[field] = ordinal
                ordinal += 1
            }
        }
        self.rows = rows
        self.markers = markers
        terminal = latest
        let reads = Self.reads(in: rows)
        var deferred: Set<Int> = []
        var deferredEntries: Set<VariableID> = []
        for row in rows {
            guard case .write(let write) = row, case .insert(.read(.entry(let entry)), _) = write.value,
                  entry == write.target, latest[entry] == write.ordinal, reads[.entry(entry)] == 1,
                  reads[.write(entry, write.ordinal)] == nil else { continue }
            deferred.insert(write.ordinal)
            deferredEntries.insert(entry)
        }
        deferredSetWrites = deferred
        entryReads = Set(reads.keys.compactMap { origin in
            guard case .entry(let field) = origin else { return nil }
            return field
        }).subtracting(deferredEntries)
    }
}

extension NativeFieldIdentityPlan {
    /// Batch one has no process, configuration, hidden state, or collection storage conversion.
    static func resolve(
        program: IRProgram, surface: GeneratedSurface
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
            guard let plan = Self(source: action, fields: fields, markers: markers) else { continue }
            guard program.layout.actions.indices.contains(action.ordinal) else {
                throw ResolvedSwiftAssumptions.missing(action.action, offset: action.offset)
            }
            let resolved = program.layout.actions[action.ordinal]
            guard resolved.id.ordinal == action.ordinal, !resolved.isTermination,
                  resolved.declaration.name.utf8.elementsEqual(action.action.utf8) else {
                throw ResolvedSwiftAssumptions.missing(action.action, offset: action.offset)
            }
            plans[resolved.id] = plan
        }
        return (plans, plans.isEmpty ? [] : projections)
    }

    private static func eligible(_ type: CompiledValueType?, authored: AuthoredSwiftType?) -> Bool {
        switch (type, authored) {
        case (.int, _), (.bool, _), (.set(.int), .swiftSet(.int)), (.set(.bool), .swiftSet(.bool)): return true
        default: return false
        }
    }
}
