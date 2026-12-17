import SwiftTLA

/// How a checked view (`assertView`) reads a value whose declared type does not convert. A view may fail on
/// some values, so a route can leave a value without an alternative.
struct CheckedProjectionRoutes: Sendable {
    enum Injection: Equatable, Sendable {
        case route(ResolvedUnionInjection)
        /// No alternative holds the value.
        case unmatched
    }

    private(set) var unions: [ResolvedProjectionPair: Injection] = [:]
    /// For each field of the target record, in order, the index of the source field with its name.
    private(set) var recordFields: [ResolvedProjectionPair: [Int]] = [:]
    private var planned: Set<ResolvedProjectionPair> = []

    /// Plan the view and each component it reads that does not convert. `checks` already records the parts
    /// that do.
    mutating func resolve(
        _ source: CompiledValueType, to target: CompiledValueType, in types: CompiledTypeContext,
        checks: inout [ResolvedProjectionPair: ResolvedReadProjection]
    ) {
        var pending: [ResolvedProjectionPair] = [.init(source: source, target: target)]
        while let pair = pending.popLast() {
            guard planned.insert(pair).inserted,
                  !types.canProjectRead(pair.source, to: pair.target, checks: &checks) else { continue }
            if let sources = pair.source.unionAlternatives {
                pending += sources.map { .init(source: $0, target: pair.target) }
            } else if let targets = pair.target.unionAlternatives {
                let injection = Self.injection(pair.source, into: targets, in: types, checks: &checks)
                unions[pair] = injection
                switch injection {
                case .route(.alternative(let index)):
                    pending.append(.init(source: pair.source, target: targets[index]))
                case .route(.members):
                    pending += Self.members(of: pair.source, viewedAs: pair.target, in: types, checks: &checks)
                        .map { .init(source: .finite([$0]), target: pair.target) }
                case .unmatched: break
                }
            } else if let inputs = pair.source.recordFields, let outputs = pair.target.recordFields {
                guard let fields = Self.fieldIndices(from: inputs, to: outputs) else { continue }
                recordFields[pair] = fields
                pending += zip(fields, outputs).map { .init(source: inputs[$0].type, target: $1.type) }
            } else {
                pending += Self.collectionComponents(of: pair)
            }
        }
    }

    private static func injection(
        _ source: CompiledValueType, into alternatives: [CompiledValueType],
        in types: CompiledTypeContext, checks: inout [ResolvedProjectionPair: ResolvedReadProjection]
    ) -> Injection {
        if let index = alternatives.firstIndex(of: source) { return .route(.alternative(index)) }
        if types.membersConvertSeparately(source) { return .route(.members) }
        for index in alternatives.indices where accepts(source, as: alternatives[index], in: types, checks: &checks) {
            return .route(.alternative(index))
        }
        if let fields = source.recordFields {
            let records = alternatives.indices.filter { index in
                alternatives[index].recordFields.map { fieldIndices(from: fields, to: $0) != nil } == true
            }
            if records.count == 1 { return .route(.alternative(records[0])) }
        }
        return [.int, .bool, .string, .modelValue].contains(source) ? .route(.members) : .unmatched
    }

    /// A view takes the first alternative that holds the value, as membership in a union of sets does.
    private static func accepts(
        _ source: CompiledValueType, as target: CompiledValueType,
        in types: CompiledTypeContext, checks: inout [ResolvedProjectionPair: ResolvedReadProjection]
    ) -> Bool {
        if types.canProjectRead(source, to: target, checks: &checks) { return true }
        guard case .finite = source, let alternatives = target.unionAlternatives else { return false }
        return alternatives.contains { accepts(source, as: $0, in: types, checks: &checks) }
    }

    private static func fieldIndices(from source: [CompiledFieldType], to target: [CompiledFieldType]) -> [Int]? {
        guard source.count == target.count else { return nil }
        let fields = target.compactMap { output in source.firstIndex { $0.name == output.name } }
        return fields.count == target.count ? fields : nil
    }

    private static func members(
        of source: CompiledValueType, viewedAs target: CompiledValueType,
        in types: CompiledTypeContext, checks: inout [ResolvedProjectionPair: ResolvedReadProjection]
    ) -> [CompiledValue] {
        if let declared = types.enums.declaredMembers(of: source) { return declared }
        return types.enums.finiteMembers(of: target).filter {
            types.canProjectRead(.finite([$0]), to: source, checks: &checks)
        }
    }

    private static func collectionComponents(of pair: ResolvedProjectionPair) -> [ResolvedProjectionPair] {
        switch (pair.source, pair.target) {
        case (.set(let a), .set(let b)), (.array(let a), .array(let b)):
            return [.init(source: a, target: b)]
        case (.dictionary(let key, let value), .dictionary(let targetKey, let targetValue)):
            return [.init(source: key, target: targetKey), .init(source: value, target: targetValue)]
        case (.tuple(let source), .array(let element)):
            return source.map { .init(source: $0, target: element) }
        case (.tuple(let source), .tuple(let target)) where source.count == target.count:
            return zip(source, target).map { .init(source: $0, target: $1) }
        default: return []
        }
    }
}

extension IRProgram {
    /// The alternative of the union `target` that a value of `source` enters, or nil when a checked view of it fails.
    func unionInjection(from source: CompiledValueType, to target: CompiledValueType) throws -> ResolvedUnionInjection? {
        if case .union(let route) = resolvedProjection(source: source, to: target) { return route }
        guard let injection = checkedProjectionRoutes.unions[.init(source: source, target: target)] else {
            throw Self.invalidConversion(from: source, to: target)
        }
        if case .route(let route) = injection { return route }
        return nil
    }

    static func invalidConversion(from source: CompiledValueType, to target: CompiledValueType) -> CompilationDiagnostic {
        CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "expression.conversion", expected: "the route that type checking chose for this conversion",
            actual: "no valid route from \(source.swiftType) to \(target.swiftType)",
            nextSafeAction: "Report this compiler resolution failure.")
    }

    /// Each stored route must name an alternative that its own component conversion accepts.
    func validateProjections() throws {
        let invalid: [ResolvedProjectionPair] = projections.filter { !isValid($0.value, for: $0.key) }.map(\.key)
            + checkedProjectionRoutes.unions.filter { !isValid($0.value, for: $0.key) }.map(\.key)
            + checkedProjectionRoutes.recordFields.filter { !isValid($0.value, for: $0.key) }.map(\.key)
        func name(_ pair: ResolvedProjectionPair) -> String { "\(pair.source.swiftType) -> \(pair.target.swiftType)" }
        if let pair = invalid.min(by: { name($0) < name($1) }) {
            throw Self.invalidConversion(from: pair.source, to: pair.target)
        }
    }

    private func isValid(_ projection: ResolvedReadProjection, for pair: ResolvedProjectionPair) -> Bool {
        switch projection {
        case .rejected: return false
        case .standard:
            guard let sources = pair.source.unionAlternatives else { return pair.target.unionAlternatives == nil }
            return sources.allSatisfy { canProject(source: $0, to: pair.target) }
        case .union(.alternative(let index)):
            guard let alternatives = pair.target.unionAlternatives, alternatives.indices.contains(index) else { return false }
            return canProject(source: pair.source, to: alternatives[index])
        case .union(.members):
            guard let members = enums.declaredMembers(of: pair.source), pair.source != .finite([members[0]]) else { return false }
            return members.allSatisfy { canProject(source: .finite([$0]), to: pair.target) }
        }
    }

    private func isValid(_ injection: CheckedProjectionRoutes.Injection, for pair: ResolvedProjectionPair) -> Bool {
        guard let alternatives = pair.target.unionAlternatives else { return false }
        let routes = checkedProjectionRoutes
        switch injection {
        case .unmatched:
            return !alternatives.contains { canProject(source: pair.source, to: $0) }
        case .route(.alternative(let index)):
            guard alternatives.indices.contains(index) else { return false }
            let component = ResolvedProjectionPair(source: pair.source, target: alternatives[index])
            if canProject(source: component.source, to: component.target) || routes.recordFields[component] != nil { return true }
            return routes.unions[component].map { $0 != .unmatched } ?? false
        case .route(.members):
            return (enums.declaredMembers(of: pair.source) ?? []).allSatisfy { member in
                let component = ResolvedProjectionPair(source: .finite([member]), target: pair.target)
                return canProject(source: component.source, to: component.target) || routes.unions[component] != nil
            }
        }
    }

    private func isValid(_ fields: [Int], for pair: ResolvedProjectionPair) -> Bool {
        guard let inputs = pair.source.recordFields, let outputs = pair.target.recordFields,
              fields.count == outputs.count, inputs.count == outputs.count else { return false }
        return zip(fields, outputs).allSatisfy { inputs.indices.contains($0) && inputs[$0].name == $1.name }
    }
}
