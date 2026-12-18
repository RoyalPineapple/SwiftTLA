import SwiftTLA

/// A condition over initial states and the temporal formula selected there.
@_documentation(visibility: internal)
public struct _RenderedTemporalObligation: Sendable, Equatable {
    let conditionSource: TLAExpressionSource
    let propertySource: TLAExpressionSource

    package var initialCondition: String { conditionSource.description }
    package var property: String { propertySource.description }

    init(conditionSource: TLAExpressionSource, propertySource: TLAExpressionSource) {
        self.conditionSource = conditionSource
        self.propertySource = propertySource
    }

    func binding(_ name: String, to value: TLAValue) throws -> Self {
        let argument = try TLAExpressionSource.literal(value)
        func bind(_ body: TLAExpressionSource) throws -> TLAExpressionSource {
            try .assembled("LET \(name) == \(argument) IN \(body)")
        }
        return try Self(conditionSource: bind(conditionSource), propertySource: bind(propertySource))
    }
}

extension TLAEmitter {
    func temporalObligations(_ expression: TemporalCondition<CompiledStateQuery>) throws -> [_RenderedTemporalObligation]? {
        func containsConditional(_ condition: TemporalCondition<CompiledStateQuery>) -> Bool {
            switch condition {
            case .conditional: true
            case .all(let children): children.contains(where: containsConditional)
            default: false
            }
        }
        guard containsConditional(expression) else { return nil }
        func visit(_ condition: TemporalCondition<CompiledStateQuery>, path: [(TLAExpressionSource, Bool)]) throws -> [_RenderedTemporalObligation] {
            switch condition {
            case .conditional(let predicate, let yes, let no):
                let guardSource = try stateSource(predicate.expression)
                return try visit(yes, path: path + [(guardSource, true)])
                    + visit(no, path: path + [(guardSource, false)])
            case .all(let children) where !children.isEmpty:
                return try children.flatMap { try visit($0, path: path) }
            default:
                var initial = try TLAExpressionSource.literal(.bool(true))
                let excluded = try TLAExpressionSource.literal(.bool(false))
                for (predicate, selected) in path.reversed() {
                    initial = selected
                        ? try predicate.ifThen(initial, otherwise: excluded)
                        : try predicate.ifThen(excluded, otherwise: initial)
                }
                return [.init(conditionSource: initial, propertySource: try temporalSource(condition))]
            }
        }
        return try visit(expression, path: [])
    }
}
