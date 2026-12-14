import TLAPlusSyntax
import SwiftTLA

/// A condition over initial states and the temporal formula selected there.
@_documentation(visibility: internal)
public struct _RenderedTemporalObligation: Sendable, Equatable {
    let conditionSource: TLAExpressionSource
    let propertySource: TLAExpressionSource

    package var initialCondition: String { conditionSource.description }
    package var property: String { propertySource.description }

    public init(initialCondition: String, property: String) {
        self.init(conditionSource: .text(initialCondition), propertySource: .text(property))
    }

    init(conditionSource: TLAExpressionSource, propertySource: TLAExpressionSource) {
        self.conditionSource = conditionSource
        self.propertySource = propertySource
    }

    func binding(_ name: String, to value: TLAValue) throws -> Self {
        let argument = TLAExpressionSource.literal(value)
        func bind(_ body: TLAExpressionSource) throws -> TLAExpressionSource {
            try .assembling([argument, body], spelling: { "LET \(name) == \(argument) IN \(body)" }) {
                let definition = try OperatorDeclSyntax(name, body: $0[0])
                return try LetInExprSyntax(definitions: [definition], body: $0[1]).expression
            }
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
                var initial = TLAExpressionSource.literal(.bool(true))
                let excluded = TLAExpressionSource.literal(.bool(false))
                for (predicate, selected) in path.reversed() {
                    initial = selected
                        ? predicate.ifThen(initial, otherwise: excluded)
                        : predicate.ifThen(excluded, otherwise: initial)
                }
                return [.init(conditionSource: initial, propertySource: try temporalSource(condition))]
            }
        }
        return try visit(expression, path: [])
    }
}
