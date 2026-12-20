import Foundation

/// A modeled value is also a constant typed expression of itself.
public protocol TLAValueType: TLAValueConvertible, TypedExpression, Sendable where ExpressionValue == Self {
  static var defaultValue: Self { get }
  static var formalValueShape: FormalValueShape { get }
  init?(formalValue: TLAValue)
  /// Whether two values have equal formal values (see `_FormalHash`).
  static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool
  /// Feeds the canonical input of the value's formal value (see `_FormalHash`).
  static func _formalHash(_ value: Self, into hasher: inout Hasher)
  /// The formal values this type can have (see `_FormalKind`).
  static var _formalKind: _FormalKind { get }
}

/// A formal value whose alternatives are records.
public protocol FormalRecordValue: TLAValueType {}

extension TypedExpression where ExpressionValue: FormalRecordValue {
  /// The fields present in this record value, including a selected union alternative.
  public var recordFields: Expr<Set<String>> { Expr(.domain(stateExpr)) }
}

/// Generated record metadata used at the typed source/formal boundary.
public protocol _GeneratedRecordValue: FormalRecordValue {
  static func _formalRecordFieldName(_ keyPath: PartialKeyPath<Self>) -> String?
}
extension _GeneratedRecordValue {
  public static func _formalRecordDefault<Field: TLAValueType>(for keyPath: KeyPath<Self, Field>) -> Field {
    Field.defaultValue
  }
  public static func _formalRecordShape<Field: TLAValueType>(for keyPath: KeyPath<Self, Field>) -> FormalValueShape {
    Field.formalValueShape
  }
  public static func _formalRecordValue<Field: TLAValueType>(_ value: TLAValue, for keyPath: KeyPath<Self, Field>) -> Field? {
    guard let field = Field(formalValue: value), field.preservesFormalValue(value) else { return nil }
    return field
  }
}
extension TLAValueType {
  public var expr: Expr<Self> { Expr(self) }
  public var stateExpr: StateExpr { expr.stateExpr }
  public static var formalValueShape: FormalValueShape { .unsupported(String(reflecting: Self.self)) }

  func preservesFormalValue(_ original: TLAValue) -> Bool {
    sourceIssue == nil && CompiledValue(formal: tlaValue).formallyEquals(CompiledValue(formal: original))
  }
}

extension Int: TLAValueType {
  public static var formalValueShape: FormalValueShape { .integer }
  public static var defaultValue: Int { 0 }
  public init?(formalValue: TLAValue) {
    guard case .int(let value) = formalValue else { return nil }
    self = value
  }
}
extension Bool: TLAValueType {
  public static var formalValueShape: FormalValueShape { .boolean }
  public static var defaultValue: Bool { false }
  public init?(formalValue: TLAValue) {
    guard case .bool(let value) = formalValue else { return nil }
    self = value
  }
}
/// A model string is a Swift `String`. Swift compares, hashes and orders strings by canonical equivalence, and a
/// string's formal value is its canonical composition (NFC), so a composed and a decomposed "é" are one value in
/// the machine and in TLA+. On NFC strings Swift's order is TLA+'s: UTF-8 keeps the order of Unicode scalars.
extension String: TLAValueType, FormalCollectionElement {
  @inlinable public static var _formalKind: _FormalKind { .string }
  public static var formalValueShape: FormalValueShape { .string }
  public static var defaultValue: String { "" }
  public init?(formalValue: TLAValue) {
    guard case .string(let value) = formalValue else { return nil }
    self = value
  }
  /// Swift's `==` is canonical equivalence, which is equality of the two canonical compositions.
  @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { lhs == rhs }
  @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
    _FormalHash.string(value._canonicalComposition, into: &hasher)
  }
  @inlinable public static func equal(_ lhs: Self, _ rhs: Self) -> Bool { lhs == rhs }
  @inlinable public static func hash(_ value: Self, into hasher: inout Hasher) { hasher.combine(value) }
}

extension TLAValueType where Self: RawRepresentable, Self.RawValue == Int {
  public var tlaValue: TLAValue { .int(rawValue) }
  public init?(formalValue: TLAValue) {
    guard case .int(let rawValue) = formalValue,
          let value = Self(rawValue: rawValue),
          value.preservesFormalValue(formalValue) else { return nil }
    self = value
  }
}

extension TLAValueType where Self: RawRepresentable, Self.RawValue == String {
  public var tlaValue: TLAValue { .canonicalSwiftString(rawValue) }
  public init?(formalValue: TLAValue) {
    let rawValue: String
    switch formalValue {
    case .string(let value), .constant(let value): rawValue = value
    default: return nil
    }
    guard let value = Self(rawValue: rawValue),
          value.preservesFormalValue(formalValue) else { return nil }
    self = value
  }
}

extension TypedExpression where ExpressionValue: CaseIterable & RawRepresentable, ExpressionValue.RawValue == String {
  public var rawValue: Expr<String> {
    Expr(stateExpr.stringRawValue(cases: ExpressionValue.allCases.map { ($0.tlaValue, $0.rawValue) }))
  }
}

extension StateExpr {
  package func stringRawValue(cases: [(TLAValue, String)]) -> Self {
    if cases.allSatisfy({ $0.0 == .canonicalSwiftString($0.1) }) {
      return .assertView(self, .string)
    }
    let name = Self.freshBoundName("__rawValue", avoiding: freeVariableNames)
    let branches = cases.flatMap { key, raw in
      [Self.equal(.variable(name), .value(key)), .value(.canonicalSwiftString(raw))]
    }
    return .letValue(name, self, .caseExpr(branches, nil))
  }
}

extension TLAValue: TLAValueType {
  public static var defaultValue: TLAValue { .int(0) }
  public init?(formalValue: TLAValue) { self = formalValue }
}

extension TLARecord: TLAValueType {
  public static var defaultValue: TLARecord { TLARecord([]) }
  public init?(formalValue: TLAValue) {
    guard case .record(let value) = formalValue else { return nil }
    self = value
  }
  public var tlaValue: TLAValue { .record(self) }
}

// MARK: - Expr<T>

/// A formal expression whose value type is known to Swift.
public protocol TypedExpression<ExpressionValue>: StateExprConvertible, Sendable {
  associatedtype ExpressionValue: TLAValueType
  var expr: Expr<ExpressionValue> { get }
}

extension TypedExpression where ExpressionValue: _GeneratedRecordValue {
  @_disfavoredOverload
  public subscript<Field: TLAValueType>(dynamicMember keyPath: KeyPath<ExpressionValue, Field>) -> Expr<Field> {
    guard let name = ExpressionValue._formalRecordFieldName(keyPath) else {
      return Expr(.sourceIssue(.recordField(type: String(reflecting: ExpressionValue.self))))
    }
    return Expr(.recordAccess(stateExpr, name))
  }
}

/// Phantom-typed expression: `Expr<Int>` can only be assigned to `Var<Int>`.
@dynamicMemberLookup
public struct Expr<T: TLAValueType>: TypedExpression {
  public var expr: Self { self }
  public let raw: StateExpr
  @_disfavoredOverload
  public init(_ raw: StateExpr) { self.raw = raw }
  public init(_ value: T) { raw = value.sourceIssue.map(StateExpr.sourceIssue) ?? .value(value.tlaValue) }
  public var stateExpr: StateExpr { raw }


}

extension Expr: ExpressibleByBooleanLiteral where T == Bool {
  public init(booleanLiteral value: Bool) { self.init(value) }
}

public struct Var<T: TLAValueType>: Sendable, CustomStringConvertible, SpecComponent {
  public let name: String
  public let initial: TLAValue?
  public let sourceIssue: SourceModelIssue?

  public init(_ name: String, _ value: T) {
    self.name = name
    self.initial = value.tlaValue
    self.sourceIssue = value.sourceIssue
  }
  public init(_ name: String? = nil, _ initial: TLAValue? = nil) {
    self.name = name ?? ""
    self.initial = initial
    self.sourceIssue = nil
  }
  public var description: String { name }
  /// Type-safe assignment: `Var<Int>.becomes(5)` — only values matching T.
  @discardableResult
  public func becomes(_ value: T) -> ActionExpr { .assign(.named(name), value.stateExpr) }
  /// Type-safe assignment: `Var<Int>.becomes(x + 1)` — an expression with value type T.
  @discardableResult
  public func becomes(_ expr: some TypedExpression<T>) -> ActionExpr { .assign(.named(name), expr.stateExpr) }
  /// Returns `UNCHANGED x` — the variable stays the same in the next state.
  public var stays: ActionExpr { .unchanged(.named(name)) }

}

extension Var: TypedExpression {
  public var expr: Expr<T> { Expr(stateExpr) }
}

/// Attaches a guard condition to an action.
/// `x.becomes(1).when(x == 0)` produces `(x == 0) /\ x' = 1`.
extension ActionExpr {
  @discardableResult
  public func when(_ condition: some TypedExpression<Bool>) -> ActionExpr {
    .and(.guard_(condition.stateExpr), self)
  }
}

public protocol StateExprConvertible: Sendable { var stateExpr: StateExpr { get } }
extension StateExpr: StateExprConvertible { public var stateExpr: StateExpr { self } }
extension Var: StateExprConvertible { public var stateExpr: StateExpr { .variable(name) } }

public protocol TLAValueConvertible: Sendable {
  var tlaValue: TLAValue { get }
  var sourceIssue: SourceModelIssue? { get }
}

extension TLAValueConvertible {
  public var sourceIssue: SourceModelIssue? { nil }
}

extension TLAValue: TLAValueConvertible { public var tlaValue: TLAValue { self } }
extension Int: TLAValueConvertible { public var tlaValue: TLAValue { .int(self) } }
extension Bool: TLAValueConvertible { public var tlaValue: TLAValue { .bool(self) } }
extension String: TLAValueConvertible { public var tlaValue: TLAValue { .canonicalSwiftString(self) } }

extension String {
  /// The string's formal spelling: its canonical composition (Unicode NFC). An ASCII string is already composed.
  @inlinable public var _canonicalComposition: String {
    utf8.allSatisfy { $0 < 0x80 } ? self : precomposedStringWithCanonicalMapping
  }
}

// MARK: - Arithmetic (Var<Int> only)

// Raw operators are confined to explicit formal expressions.
extension StateExpr {
  public static func +(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .add(lhs, rhs) }
  public static func -(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .subtract(lhs, rhs) }
  public static func *(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .multiply(lhs, rhs) }
  public static func /(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .divide(lhs, rhs) }
  public static func %(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .modulo(lhs, rhs) }
  public static func ==(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .equal(lhs, rhs) }
  public static func !=(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .notEqual(lhs, rhs) }
  public static func <(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .lessThan(lhs, rhs) }
  public static func <=(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .lessOrEqual(lhs, rhs) }
  public static func >(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .greaterThan(lhs, rhs) }
  public static func >=(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .greaterOrEqual(lhs, rhs) }
  public static func &&(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .and(lhs, rhs) }
  public static func ||(lhs: StateExpr, rhs: StateExpr) -> StateExpr { .or(lhs, rhs) }
  public static prefix func -(value: StateExpr) -> StateExpr { .negate(value) }
  public static prefix func !(value: StateExpr) -> StateExpr { .not(value) }
}

extension StateExpr {
  public func isIn(_ set: some StateExprConvertible) -> StateExpr { .in(self, set.stateExpr) }
  public func union(_ other: some StateExprConvertible) -> StateExpr {
    .union(self, other.stateExpr)
  }
  public func intersection(_ other: some StateExprConvertible) -> StateExpr {
    .intersection(self, other.stateExpr)
  }
  public func subtracting(_ other: some StateExprConvertible) -> StateExpr {
    .setDifference(self, other.stateExpr)
  }
  public func isSubset(of other: some StateExprConvertible) -> StateExpr {
    .subset(self, other.stateExpr)
  }
  public func updated(at key: some StateExprConvertible, to value: some StateExprConvertible)
    -> StateExpr { .except(self, key.stateExpr, value.stateExpr) }
  public func applying(_ argument: some StateExprConvertible) -> StateExpr {
    .functionApply(self, argument.stateExpr)
  }
  public var cardinality: StateExpr { .cardinality(self) }
  public var flattened: StateExpr { .unionAll(self) }
  public var subsets: StateExpr { .powerSet(self) }
  public var domain: StateExpr { .domain(self) }
  public var count: StateExpr { .tupleLength(self) }
  public var head: StateExpr { .tupleHead(self) }
  public var tail: StateExpr { .tupleTail(self) }
  public func filtering(_ predicate: StateExpr) -> StateExpr {
    .setFilter(self, generatedBinderName(), predicate)
  }
  public func mapping(_ expression: StateExpr) -> StateExpr {
    .setMap(expression, generatedBinderName(), self)
  }
  public func appending(_ element: StateExpr) -> StateExpr { .tupleAppend(self, element) }
  public func concatenating(_ other: StateExpr) -> StateExpr { .tupleConcatenate(self, other) }
  public func at(_ index: Int) -> StateExpr { .tupleAccess(self, index) }
  public func integerDivided(by divisor: some StateExprConvertible) -> StateExpr {
    .integerDivide(self, divisor.stateExpr)
  }

  public static func set(_ elements: [some StateExprConvertible]) -> StateExpr {
    .setLiteral(elements.map(\.stateExpr))
  }
  public static func any(from set: StateExpr) -> StateExpr {
    let qv = generatedBinderName()
    return .choose(set, qv, .value(.bool(true)))
  }
  public static func tuple(_ elements: [some StateExprConvertible]) -> StateExpr {
    .tupleLiteral(elements.map(\.stateExpr))
  }
  public static func record(_ fields: [String: StateExpr]) -> StateExpr { .recordLiteral(.init(fields)) }
  public static func enabled(_ action: ActionDecl) -> StateExpr { .enabledAction(action.name) }

  // MARK: - Var-based bound variables

  public static func forAll(
    _ variable: Var<some TLAValueType>, in set: StateExpr, _ body: StateExpr
  ) -> StateExpr {
    .forAll(set, variable.name, body)
  }
  public static func exists(
    _ variable: Var<some TLAValueType>, in set: StateExpr, _ body: StateExpr
  ) -> StateExpr {
    .exists(set, variable.name, body)
  }
  public static func choose(
    _ variable: Var<some TLAValueType>, from set: StateExpr, matching predicate: StateExpr
  ) -> StateExpr {
    .choose(set, variable.name, predicate)
  }
  public static func functionLiteral(
    _ variable: Var<some TLAValueType>, in domain: StateExpr, _ body: StateExpr
  ) -> StateExpr {
    .functionLiteral(domain, variable.name, body)
  }

  // MARK: - Closure-based with InvariantBuilder context

  public static func forAll(
    _ set: StateExpr,
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    @InvariantBuilder _ body: (StateExpr) -> StateExpr
  )
    -> StateExpr {
    let qv = generatedBinderName(file: file, line: line, column: column)
    return .forAll(set, qv, body(.variable(qv)))
  }
}

extension ActionExpr {
  /// Chooses a member for an explicit lexical binding. Pass that binding to
  /// guards, assignments, and operator arguments; model variables still read
  /// their current-state values throughout the action.
  public static func exists(
    _ name: String, from set: some StateExprConvertible,
    _ body: (StateExpr) -> ActionExpr
  ) -> ActionExpr {
    .existsAction(name, set.stateExpr, body(.variable(name)))
  }

  public static func ifElse(
    _ condition: some StateExprConvertible,
    then: ActionExpr, else: ActionExpr
  ) -> ActionExpr {
    .ifElse(condition.stateExpr, then, `else`)
  }

  public static func define(
    _ name: String, as value: some StateExprConvertible,
    in body: ActionExpr
  ) -> ActionExpr {
    .define(name, value.stateExpr, body)
  }
}

extension StateExpr {
  /// Shorthand for single-element set: `.set(value)` = `setLiteral([value])`.
  public static func singleton(_ element: some StateExprConvertible) -> StateExpr {
    .setLiteral([element.stateExpr])
  }
}

extension StateExpr {
  public static func `if`(
    _ condition: some StateExprConvertible, then: some StateExprConvertible,
    else: some StateExprConvertible
  ) -> StateExpr {
    .ifThenElse(condition.stateExpr, then.stateExpr, `else`.stateExpr)
  }

  public static func firstMatch(
    _ cases: (when: StateExpr, then: StateExpr)...,
    fallback: StateExpr? = nil
  ) -> StateExpr {
    .caseExpr(cases.flatMap { [$0.when, $0.then] }, fallback)
  }
}

package func renameVar(_ from: String, to: String, in expr: StateExpr) -> StateExpr {
  StateExpr.substituteVariable(from, with: .variable(to), in: expr)
}
