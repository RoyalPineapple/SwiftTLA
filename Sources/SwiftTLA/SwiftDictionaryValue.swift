public protocol FormalDictionaryValue: TLAValueType {
    associatedtype Key: TLAValueType & Hashable
    associatedtype Value: TLAValueType
}

extension Dictionary: FormalDictionaryValue where Key: TLAValueType, Value: TLAValueType {}

extension TypedExpression where ExpressionValue: FormalSetValue, ExpressionValue.Element: FormalDictionaryValue {
    @_disfavoredOverload
    public func contains<Mapping: FormalDictionaryValue>(_ mapping: some TypedExpression<Mapping>) -> Expr<Bool>
    where Mapping.Key == ExpressionValue.Element.Key, Mapping.Value == ExpressionValue.Element.Value {
        Expr(.in(mapping.stateExpr, stateExpr))
    }
}

extension TypedExpression where ExpressionValue: FormalDictionaryValue {
    public var keys: Expr<Set<ExpressionValue.Key>> { Expr(.domain(stateExpr)) }

    public func updating(
        _ key: some TypedExpression<ExpressionValue.Key>,
        to value: some TypedExpression<ExpressionValue.Value>
    ) -> Expr<ExpressionValue> {
        Expr(.except(stateExpr, key.stateExpr, value.stateExpr))
    }

    /// The dictionary that maps `key` to `value`, whether or not `key` was present.
    public func updatingValue(
        _ value: some TypedExpression<ExpressionValue.Value>,
        forKey key: some TypedExpression<ExpressionValue.Key>
    ) -> Expr<ExpressionValue> {
        Expr(.partialFunctionOverriding(stateExpr, key: key.stateExpr, value: value.stateExpr))
    }

    /// The dictionary without `key`. An absent key leaves it unchanged.
    public func removingValue(forKey key: some TypedExpression<ExpressionValue.Key>) -> Expr<ExpressionValue> {
        Expr(.functionRemovingKey(stateExpr, key: key.stateExpr))
    }

    public func updatingValue(
        _ value: ExpressionValue.Value, forKey key: some TypedExpression<ExpressionValue.Key>
    ) -> Expr<ExpressionValue> {
        updatingValue(value.expr, forKey: key)
    }

    public func updatingValue(
        _ value: some TypedExpression<ExpressionValue.Value>, forKey key: ExpressionValue.Key
    ) -> Expr<ExpressionValue> {
        updatingValue(value, forKey: key.expr)
    }

    public func updatingValue(_ value: ExpressionValue.Value, forKey key: ExpressionValue.Key) -> Expr<ExpressionValue> {
        updatingValue(value.expr, forKey: key.expr)
    }

    public func removingValue(forKey key: ExpressionValue.Key) -> Expr<ExpressionValue> {
        removingValue(forKey: key.expr)
    }
}

extension Dictionary: TLAValueType, TLAValueConvertible, TypedExpression, StateExprConvertible
where Key: TLAValueType, Value: TLAValueType {
    public static var defaultValue: Self { [:] }
    public static var formalValueShape: FormalValueShape {
        .function(key: Key.formalValueShape, value: Value.formalValueShape)
    }

    public var sourceIssue: SourceModelIssue? {
        for (key, value) in self {
            if let issue = key.sourceIssue ?? value.sourceIssue { return issue }
        }
        guard Set(keys.map(\.tlaValue)).count == count else {
            return .formalDeclaration(kind: "dictionary", name: nil,
                problem: "distinct Swift keys have the same formal value")
        }
        return nil
    }

    public var tlaValue: TLAValue {
        .function(reduce(into: [:]) { $0[$1.key.tlaValue] = $1.value.tlaValue })
    }

    public init?(formalValue: TLAValue) {
        guard case .function(let entries) = formalValue else { return nil }
        self.init()
        for (rawKey, rawValue) in entries {
            guard let key = Key(formalValue: rawKey), key.preservesFormalValue(rawKey),
                  let value = Value(formalValue: rawValue), value.preservesFormalValue(rawValue),
                  updateValue(value, forKey: key) == nil else { return nil }
        }
    }
}
