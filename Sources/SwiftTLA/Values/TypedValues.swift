public protocol FiniteTLAValueDomain: TLAValueType, Hashable, Sendable {
  static var finiteValues: [Self] { get }
}

/// Uses the upstream string "none" for a missing value of this enum.
public protocol NoneEncodedOptionalElement: CaseIterable, RawRepresentable where RawValue == String {}

extension NoneEncodedOptionalElement where Self: TLAValueType {
  package static var presentValueShape: FormalValueShape {
    .finite(typeName: String(describing: Self.self), values: allCases.map(\.tlaValue))
  }
}

extension Optional: TLAValueType, TLAValueConvertible, TypedExpression, StateExprConvertible where Wrapped: TLAValueType {
  // Marked enums use the upstream string. Ordinary optionals use the model
  // atom already used by the checker, keeping present values unchanged.
  private static var markedEnum: (any (NoneEncodedOptionalElement & TLAValueType).Type)? {
    Wrapped.self as? any (NoneEncodedOptionalElement & TLAValueType).Type
  }
  private static var missingValue: TLAValue { markedEnum == nil ? .constant("None") : .string("none") }

  public static var defaultValue: Self { nil }
  public static var formalValueShape: FormalValueShape {
    let absent = FormalValueShape.finite(typeName: "\(Wrapped.self)?", values: [missingValue])
    if let markedEnum, case .finite(_, let cases) = markedEnum.presentValueShape {
      return .finite(typeName: "\(Wrapped.self)?", values: [missingValue] + cases)
    }
    return .union(absent, Wrapped.formalValueShape)
  }
  public var tlaValue: TLAValue { map(\.tlaValue) ?? Self.missingValue }
  public var sourceIssue: SourceModelIssue? {
    if let marked = Self.markedEnum {
      if marked.presentValueShape.accepts(.string("none")) {
        return .formalDeclaration(kind: "optional", name: String(describing: Wrapped.self),
          problem: "a wrapped value uses the reserved formal string \"none\"")
      }
    } else if Wrapped.formalValueShape.accepts(.constant("None")) {
      return .formalDeclaration(kind: "optional", name: String(describing: Wrapped.self),
        problem: "a wrapped value uses the reserved formal model value None")
    }
    return flatMap(\.sourceIssue)
  }
  public init?(formalValue: TLAValue) {
    if formalValue == Self.missingValue {
      self = nil
    } else {
      guard let value = Wrapped(formalValue: formalValue), value.preservesFormalValue(formalValue) else { return nil }
      self = value
    }
    guard sourceIssue == nil else { return nil }
  }
}

extension FiniteTLAValueDomain {
  public static var formalValueShape: FormalValueShape {
    .finite(typeName: String(describing: Self.self), values: tlaValues)
  }
  package static var sourceIssue: SourceModelIssue? {
    let values = finiteValues
    let tlaValues = values.map(\.tlaValue)
    guard !values.isEmpty else {
      return .finiteDomain(type: String(reflecting: Self.self), problem: .empty)
    }
    guard Set(tlaValues).count == tlaValues.count else {
      return .finiteDomain(type: String(reflecting: Self.self), problem: .duplicate)
    }
    return nil
  }

  public static var tlaValues: [TLAValue] {
    finiteValues.map(\.tlaValue)
  }
}

public struct Function<Domain: FiniteTLAValueDomain, Range: TLAValueType>: TLAValueType, Hashable, Sendable {
  public static var formalValueShape: FormalValueShape { .unsupported("total Function view") }
  private let values: [Domain: Range]
  public let sourceIssue: SourceModelIssue?

  public init() {
    let value = Range.defaultValue
    sourceIssue = Domain.sourceIssue ?? value.sourceIssue
    values = Domain.finiteValues.reduce(into: [:]) { $0[$1] = value }
  }

  public init?(formalValue: TLAValue) {
    guard Domain.sourceIssue == nil,
          case .function(let entries) = formalValue,
          Set(entries.keys) == Set(Domain.tlaValues)
    else { return nil }
    var values: [Domain: Range] = [:]
    for (rawKey, rawValue) in entries {
      guard let key = Domain(formalValue: rawKey), key.sourceIssue == nil,
            let value = Range(formalValue: rawValue), value.sourceIssue == nil,
            values.updateValue(value, forKey: key) == nil
      else { return nil }
    }
    self.values = values
    sourceIssue = nil
  }

  public var tlaValue: TLAValue {
    .function(values.reduce(into: [:]) { $0[$1.key.tlaValue] = $1.value.tlaValue })
  }
  public static var defaultValue: Self { Self() }
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.sourceIssue == rhs.sourceIssue && lhs.tlaValue == rhs.tlaValue
  }
  public func hash(into hasher: inout Hasher) {
    hasher.combine(sourceIssue)
    hasher.combine(tlaValue)
  }

  public subscript(_ key: Domain) -> Range? { values[key] }

  public static func literal(_ entries: (Domain, any TypedExpression<Range>)...) -> Expr<Self> {
    literal(entries)
  }

  /// Constructs a total finite function from concrete Swift values.
  public static func literal(_ entries: (Domain, Range)...) -> Expr<Self> {
    literal(entries.map { ($0.0, $0.1.expr) })
  }

  private static func literal(_ entries: [(Domain, any TypedExpression<Range>)]) -> Expr<Self> {
    if let issue = Domain.sourceIssue {
      return Expr(.sourceIssue(issue))
    }
    let keys = entries.map { $0.0.tlaValue }
    let domain = Domain.tlaValues
    let duplicates = Dictionary(grouping: keys, by: { $0 })
      .compactMap { $0.value.count > 1 ? $0.key : nil }
      .sorted()
    let missing = Set(domain).subtracting(keys).sorted()
    guard duplicates.isEmpty, missing.isEmpty else {
      return Expr(.sourceIssue(.functionLiteral(
        domain: String(reflecting: Domain.self),
        duplicateValues: duplicates.map(\.description),
        missingValues: missing.map(\.description)
      )))
    }

    let binding = "_typedFunctionEntry"
    let pairs = entries.flatMap { entry in
      [StateExpr.equal(.variable(binding), entry.0.stateExpr), entry.1.stateExpr]
    }
    return Expr(
      .functionLiteral(.setLiteral(domain.map(StateExpr.value)), binding, .caseExpr(pairs, nil)))
  }

}

public struct PartialFunction<Domain: FiniteTLAValueDomain, Range: TLAValueType>: TLAValueType, Hashable, Sendable {
  public static var formalValueShape: FormalValueShape { .function(key: Domain.formalValueShape, value: Range.formalValueShape) }
  private let values: [Domain: Range]
  public let sourceIssue: SourceModelIssue?

  public init() {
    values = [:]
    sourceIssue = Domain.sourceIssue
  }

  public init?(formalValue: TLAValue) {
    guard Domain.sourceIssue == nil,
          case .function(let entries) = formalValue,
          Set(entries.keys).isSubset(of: Set(Domain.tlaValues))
    else { return nil }
    var values: [Domain: Range] = [:]
    for (rawKey, rawValue) in entries {
      guard let key = Domain(formalValue: rawKey), key.sourceIssue == nil,
            let value = Range(formalValue: rawValue), value.sourceIssue == nil,
            values.updateValue(value, forKey: key) == nil
      else { return nil }
    }
    self.values = values
    sourceIssue = nil
  }

  public var tlaValue: TLAValue {
    .function(values.reduce(into: [:]) { $0[$1.key.tlaValue] = $1.value.tlaValue })
  }
  public static var defaultValue: Self { Self() }
  public static var empty: Expr<Self> { Self().expr }
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.sourceIssue == rhs.sourceIssue && lhs.tlaValue == rhs.tlaValue
  }
  public func hash(into hasher: inout Hasher) {
    hasher.combine(sourceIssue)
    hasher.combine(tlaValue)
  }

  public subscript(_ key: Domain) -> Range? { values[key] }

  public static func literal(_ entries: (Domain, any TypedExpression<Range>)...) -> Expr<Self> {
    literal(entries)
  }

  public static func literal(_ entries: (Domain, Range)...) -> Expr<Self> {
    literal(entries.map { ($0.0, $0.1.expr) })
  }

  private static func literal(_ entries: [(Domain, any TypedExpression<Range>)]) -> Expr<Self> {
    if let issue = Domain.sourceIssue {
      return Expr(.sourceIssue(issue))
    }
    let keys = entries.map { $0.0.tlaValue }
    let duplicates = Dictionary(grouping: keys, by: { $0 })
      .compactMap { $0.value.count > 1 ? $0.key : nil }
      .sorted()
    guard duplicates.isEmpty else {
      return Expr(.sourceIssue(.functionLiteral(
        domain: String(reflecting: Domain.self),
        duplicateValues: duplicates.map(\.description),
        missingValues: []
      )))
    }
    guard entries.isEmpty == false else {
      return Expr(.value(.function([:])))
    }
    let binding = "_typedPartialFunctionEntry"
    let pairs = entries.flatMap { entry in
      [StateExpr.equal(.variable(binding), entry.0.stateExpr), entry.1.stateExpr]
    }
    return Expr(.functionLiteral(.setLiteral(keys.map(StateExpr.value)), binding, .caseExpr(pairs, nil)))
  }
}

/// The formal range of a finite function, using the upstream `Functions.Range`
/// operator when that module is imported by the surrounding specification.
public func Range<Mapping: FormalDictionaryValue>(
  _ function: some TypedExpression<Mapping>
) -> Expr<Set<Mapping.Value>> where Mapping.Value: Hashable {
  FormalCall("Range", function)
}

/// Chooses an injective sequence containing exactly the members of a formal set.
///
/// This is the standard TLA+ `CHOOSE f \in [1..Cardinality(S) -> S] :
/// IsInjective(f)` expression. The choice remains symbolic in the formal
/// specification and is evaluated by the compiled runtime.
public func InjectiveSequence<Domain: FormalSetValue>(
  from values: some TypedExpression<Domain>
) -> Expr<[Domain.Element]> {
  Expr(.choose(
    .functionSet(.integerRange(.int(1), .cardinality(values.stateExpr)), values.stateExpr),
    "f",
    .operatorApplication(.reference("IsInjective", arity: 1), [.value(.variable("f"))])
  ))
}

/// The bounded TLA+ function space from one finite domain to a finite set of
/// values.
public func Functions<Domain: FiniteTLAValueDomain, Range: FormalSetValue>(
  from domain: FiniteDomain<Domain>,
  to values: some TypedExpression<Range>
) -> Expr<SetExpr<Function<Domain, Range.Element>>> {
  Expr(.functionSet(.setLiteral(domain.members.map(\.stateExpr)), values.stateExpr))
}

/// All total functions over the supplied finite domain, including parameter-bound domains.
public func Functions<Domain: FormalSetValue, Range: FormalSetValue>(
  from domain: some TypedExpression<Domain>,
  to values: some TypedExpression<Range>
) -> Expr<SetExpr<[Domain.Element: Range.Element]>> where Domain.Element: Hashable {
  Expr(.functionSet(domain.stateExpr, values.stateExpr))
}

/// Sums integer function values over a finite domain. Import
/// `FunctionsModule.module` so the formal output has `SumFunctionOnSet`.
public func Sum<Mapping: FormalDictionaryValue, Domain: FormalSetValue>(
  _ function: some TypedExpression<Mapping>,
  over domain: some TypedExpression<Domain>
) -> Expr<Int> where Mapping.Key == Domain.Element, Mapping.Value == Int {
  Expr(.setSum(function.stateExpr, domain.stateExpr))
}

/// The mathematical integer domain, rendered as TLA+ `Int`.
extension Int {
  public static var all: Expr<Set<Int>> { Expr(.integerSet) }
}

extension _NativeString {
  /// The mathematical string domain, rendered as TLA+ `STRING`.
  public static var all: Expr<Set<_NativeString>> { Expr(.stringSet) }
}

extension Bool {
  /// Both values a Boolean state variable can take.
  public static var all: Expr<Set<Bool>> {
    Expr(.setLiteral([false.stateExpr, true.stateExpr]))
  }
}

/// All subsets of the supplied formal set.
public func Subsets<Domain: FormalSetValue>(
  of values: some TypedExpression<Domain>
) -> Expr<SetExpr<Domain>> {
  Expr(.powerSet(values.stateExpr))
}

// swiftlint:disable identifier_name
/// All non-empty subsets of a finite formal set.
///
/// The choice domain used by a PlusCal `with` statement such as
/// `rk \in SUBSET Key \ { { } }`.
public func NonEmptySubsets<Domain: FormalSetValue>(
  of values: some TypedExpression<Domain>
) -> Expr<SetExpr<Domain>> {
  let emptySet = StateExpr.setLiteral([])
  return Expr(.setDifference(.powerSet(values.stateExpr), .setLiteral([emptySet])))
}
// swiftlint:enable identifier_name

/// Narrows a finite typed set with a TLA+ predicate.
public func Where<Domain: FormalSetValue, Predicate: TypedExpression<Bool>>(
  _ candidates: some TypedExpression<Domain>,
  file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
  matching predicate: (WithValue<Domain.Element>) -> Predicate
) -> Expr<Domain> {
  let binding = generatedBinderName(file: file, line: line, column: column)
  return Expr<Domain>(.setFilter(
    candidates.stateExpr,
    binding,
    predicate(WithValue<Domain.Element>(expression: .variable(binding))).stateExpr
  ))
}

/// Selects one value from a finite formal domain.
///
/// The choice remains symbolic and is evaluated against the current model state.
public func Select<Domain: FormalSetValue, Predicate: TypedExpression<Bool>>(
  from candidates: some TypedExpression<Domain>,
  file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
  matching predicate: (WithValue<Domain.Element>) -> Predicate
) -> Expr<Domain.Element> {
  let binding = generatedBinderName(file: file, line: line, column: column)
  let preferredType: _SelectionResultTypeHint? = switch Domain.Element.formalValueShape {
  case .integer: .init(.integer)
  case .boolean: .init(.boolean)
  case .finite(let name, let values): .init(.finite(typeName: name, values: values))
  default: nil
  }
  return Expr(.choose(
    candidates.stateExpr,
    binding,
    predicate(WithValue<Domain.Element>(expression: .variable(binding))).stateExpr,
    preferredType: preferredType
  ))
}

public struct SetExpr<Element: TLAValueType>: TLAValueType, Hashable, Sendable {
  public static var formalValueShape: FormalValueShape { .set(Element.formalValueShape) }
  /// The typed members of this finite formal set. Their order is unspecified.
  public let elements: [Element]
  public let sourceIssue: SourceModelIssue?

  public init() {
    elements = []
    sourceIssue = nil
  }

  /// A closed, typed finite set value.
  public init(_ elements: Element...) {
    sourceIssue = elements.lazy.compactMap(\.sourceIssue).first
    guard sourceIssue == nil else {
      self.elements = elements
      return
    }
    var members: Set<TLAValue> = []
    self.elements = elements.filter { members.insert($0.tlaValue).inserted }
  }

  public init?(formalValue: TLAValue) {
    guard case .set(let values) = formalValue else { return nil }
    var elements: [Element] = []
    for value in values {
      guard let element = Element(formalValue: value), element.sourceIssue == nil else { return nil }
      elements.append(element)
    }
    self.elements = elements
    sourceIssue = nil
  }

  public var tlaValue: TLAValue { .set(Set(elements.map(\.tlaValue))) }
  public static var defaultValue: Self { Self() }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.sourceIssue == rhs.sourceIssue && lhs.tlaValue == rhs.tlaValue
  }
  public func hash(into hasher: inout Hasher) {
    hasher.combine(sourceIssue)
    hasher.combine(tlaValue)
  }

  public static func literal(_ elements: Element...) -> Expr<Self> {
    Expr(.setLiteral(elements.map(\.stateExpr)))
  }

  public static func literal(_ elements: any TypedExpression<Element>...) -> Expr<Self> {
    Expr(.setLiteral(elements.map(\.stateExpr)))
  }
}

public protocol FormalSetValue: TLAValueType {
  associatedtype Element: TLAValueType
}
extension SetExpr: FormalSetValue {}

/// Draws one member of a nonempty finite domain on each evaluation.
public func RandomElement<Domain: FormalSetValue>(
  from domain: some TypedExpression<Domain>
) -> Expr<Domain.Element> {
  Expr(.randomElement(domain.stateExpr))
}

extension TypedExpression where ExpressionValue: FormalSetValue {
  public func intersection<Other: FormalSetValue>(
    _ other: some TypedExpression<Other>
  ) -> Expr<ExpressionValue> where Other.Element == ExpressionValue.Element {
    Expr(.intersection(stateExpr, other.stateExpr))
  }

  @_disfavoredOverload
  public var isEmpty: Expr<Bool> {
    Expr(.equal(.cardinality(stateExpr), .value(.int(0))))
  }

  @_disfavoredOverload
  public var count: Expr<Int> { cardinality }

  public var cardinality: Expr<Int> {
    Expr<Int>(.cardinality(stateExpr))
  }

  public func isSubset<Other: FormalSetValue>(of other: some TypedExpression<Other>) -> Expr<Bool>
  where Other.Element == ExpressionValue.Element {
    Expr(stateExpr.isSubset(of: other))
  }
}

/// A typed finite TLA+ tuple (sequence).
///
/// Use this typed formal sequence for ordered state.
public struct TupleExpr<Element: TLAValueType>: TLAValueType, Hashable, Sendable {
  public static var formalValueShape: FormalValueShape { .sequence(Element.formalValueShape) }
  /// The typed tuple elements, in their formal order.
  public let elements: [Element]

  public init() {
    elements = []
  }

  public init?(formalValue: TLAValue) {
    guard case .tuple(let values) = formalValue else { return nil }
    var elements: [Element] = []
    for value in values {
      guard let element = Element(formalValue: value), element.sourceIssue == nil else { return nil }
      elements.append(element)
    }
    self.elements = elements
  }

  public var tlaValue: TLAValue { .tuple(elements.map(\.tlaValue)) }
  public static var defaultValue: Self { Self() }

  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.tlaValue == rhs.tlaValue }
  public func hash(into hasher: inout Hasher) { hasher.combine(tlaValue) }

  public static func literal(_ elements: Element...) -> Expr<Self> {
    Expr(.tupleLiteral(elements.map(\.stateExpr)))
  }

  public static func literal(_ elements: any TypedExpression<Element>...) -> Expr<Self> {
    Expr(.tupleLiteral(elements.map(\.stateExpr)))
  }
}

public protocol FormalTupleValue: TLAValueType {}
public protocol FormalSequenceValue: FormalTupleValue {
  associatedtype Element: TLAValueType
}
extension TupleExpr: FormalSequenceValue {}

// Swift tuple equality keeps source issues visible until the compiler checks the literal.
// The existing formal hash can still serve Swift Hashable: unequal values may share a hash.
// Composite values compare validity during the traversal they already need for equality.
package protocol _SourceValueEquality: TLAValueType {
  func sourceEquals(_ other: Self) -> Bool
}

extension _SourceValueEquality {
  fileprivate func sourceEqualsErased(_ other: any TLAValueType) -> Bool {
    guard let other = other as? Self else { return false }
    return sourceEquals(other)
  }
}

package func sourceValuesEqual<Value: TLAValueType>(_ lhs: Value, _ rhs: Value) -> Bool {
  if let composite = lhs as? any _SourceValueEquality {
    return composite.sourceEqualsErased(rhs)
  }
  return Value._formallyEqual(lhs, rhs) && lhs.sourceIssue == rhs.sourceIssue
}

/// A typed two-member TLA+ tuple.
///
/// Use `Pair` when the two positions have different formal types. It can be
/// stored in formal state, used as a set member, and selected by a PlusCal
/// `with` binding.
public struct Pair<First: TLAValueType, Second: TLAValueType>: TLAValueType, Hashable, Sendable {
  public static var formalValueShape: FormalValueShape { .tuple([First.formalValueShape, Second.formalValueShape]) }
  public let first: First
  public let second: Second

  public init(first: First = .defaultValue, second: Second = .defaultValue) {
    self.first = first
    self.second = second
  }

  public init?(formalValue: TLAValue) {
    guard case .tuple(let values) = formalValue,
          values.count == 2,
          let first = First(formalValue: values[0]),
          let second = Second(formalValue: values[1]),
          first.sourceIssue == nil, second.sourceIssue == nil
    else { return nil }
    self.first = first
    self.second = second
  }

  public var sourceIssue: SourceModelIssue? { first.sourceIssue ?? second.sourceIssue }
  public var tlaValue: TLAValue { .tuple([first.tlaValue, second.tlaValue]) }
  public static var defaultValue: Self { Self() }

  @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool {
    First._formallyEqual(lhs.first, rhs.first) && Second._formallyEqual(lhs.second, rhs.second)
  }

  @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
    _FormalHash.tuple(count: 2, into: &hasher)
    First._formalHash(value.first, into: &hasher)
    Second._formalHash(value.second, into: &hasher)
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    sourceValuesEqual(lhs.first, rhs.first) && sourceValuesEqual(lhs.second, rhs.second)
  }

  public func hash(into hasher: inout Hasher) { Self._formalHash(self, into: &hasher) }

  public static func literal(_ first: First, _ second: Second) -> Expr<Self> {
    Expr(.tupleLiteral([first.stateExpr, second.stateExpr]))
  }

  public static func literal(_ first: some TypedExpression<First>, _ second: some TypedExpression<Second>) -> Expr<Self> {
    Expr(.tupleLiteral([first.stateExpr, second.stateExpr]))
  }
}

extension Pair: FormalTupleValue {}

extension Pair: _SourceValueEquality {
  package func sourceEquals(_ other: Self) -> Bool { self == other }
}

extension Pair: _NativeSetIdentity, FormalCollectionElement
where First: FormalCollectionElement, Second: FormalCollectionElement {
  @inlinable public static func equal(_ lhs: Self, _ rhs: Self) -> Bool {
    First.equal(lhs.first, rhs.first) && Second.equal(lhs.second, rhs.second)
  }

  @inlinable public static func hash(_ value: Self, into hasher: inout Hasher) {
    First.hash(value.first, into: &hasher)
    Second.hash(value.second, into: &hasher)
  }
}

/// A typed three-member TLA+ tuple with independently typed positions.
public struct Triple<First: TLAValueType, Second: TLAValueType, Third: TLAValueType>: TLAValueType, Hashable, Sendable {
  public static var formalValueShape: FormalValueShape {
    .tuple([First.formalValueShape, Second.formalValueShape, Third.formalValueShape])
  }
  public let first: First
  public let second: Second
  public let third: Third

  public init(first: First = .defaultValue, second: Second = .defaultValue, third: Third = .defaultValue) {
    self.first = first
    self.second = second
    self.third = third
  }

  public init?(formalValue: TLAValue) {
    guard case .tuple(let values) = formalValue,
          values.count == 3,
          let first = First(formalValue: values[0]),
          let second = Second(formalValue: values[1]),
          let third = Third(formalValue: values[2]),
          first.sourceIssue == nil, second.sourceIssue == nil, third.sourceIssue == nil
    else { return nil }
    self.first = first
    self.second = second
    self.third = third
  }

  public var sourceIssue: SourceModelIssue? { first.sourceIssue ?? second.sourceIssue ?? third.sourceIssue }
  public var tlaValue: TLAValue { .tuple([first.tlaValue, second.tlaValue, third.tlaValue]) }
  public static var defaultValue: Self { Self() }

  @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool {
    First._formallyEqual(lhs.first, rhs.first) && Second._formallyEqual(lhs.second, rhs.second)
      && Third._formallyEqual(lhs.third, rhs.third)
  }

  @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
    _FormalHash.tuple(count: 3, into: &hasher)
    First._formalHash(value.first, into: &hasher)
    Second._formalHash(value.second, into: &hasher)
    Third._formalHash(value.third, into: &hasher)
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    sourceValuesEqual(lhs.first, rhs.first) && sourceValuesEqual(lhs.second, rhs.second)
      && sourceValuesEqual(lhs.third, rhs.third)
  }

  public func hash(into hasher: inout Hasher) { Self._formalHash(self, into: &hasher) }

  public static func literal(_ first: First, _ second: Second, _ third: Third) -> Expr<Self> {
    Expr(.tupleLiteral([first.stateExpr, second.stateExpr, third.stateExpr]))
  }

  public static func literal(
    _ first: some TypedExpression<First>, _ second: some TypedExpression<Second>,
    _ third: some TypedExpression<Third>
  ) -> Expr<Self> {
    Expr(.tupleLiteral([first.stateExpr, second.stateExpr, third.stateExpr]))
  }

  public static func literal(
    _ first: some TypedExpression<First>, _ second: some TypedExpression<Second>, _ third: Third
  ) -> Expr<Self> {
    Expr(.tupleLiteral([first.stateExpr, second.stateExpr, third.stateExpr]))
  }
}

extension Triple: FormalTupleValue {}

extension Triple: _SourceValueEquality {
  package func sourceEquals(_ other: Self) -> Bool { self == other }
}

/// A typed four-member TLA+ tuple with independently typed positions.
public struct Quadruple<First: TLAValueType, Second: TLAValueType, Third: TLAValueType,
    Fourth: TLAValueType>: TLAValueType, Hashable, Sendable {
  public static var formalValueShape: FormalValueShape {
    .tuple([First.formalValueShape, Second.formalValueShape, Third.formalValueShape, Fourth.formalValueShape])
  }
  public let first: First
  public let second: Second
  public let third: Third
  public let fourth: Fourth

  public init(first: First = .defaultValue, second: Second = .defaultValue,
              third: Third = .defaultValue, fourth: Fourth = .defaultValue) {
    self.first = first
    self.second = second
    self.third = third
    self.fourth = fourth
  }

  public init?(formalValue: TLAValue) {
    guard case .tuple(let values) = formalValue, values.count == 4,
          let first = First(formalValue: values[0]),
          let second = Second(formalValue: values[1]),
          let third = Third(formalValue: values[2]),
          let fourth = Fourth(formalValue: values[3]),
          first.sourceIssue == nil, second.sourceIssue == nil, third.sourceIssue == nil,
          fourth.sourceIssue == nil else { return nil }
    self.init(first: first, second: second, third: third, fourth: fourth)
  }

  public var sourceIssue: SourceModelIssue? {
    first.sourceIssue ?? second.sourceIssue ?? third.sourceIssue ?? fourth.sourceIssue
  }
  public var tlaValue: TLAValue { .tuple([first.tlaValue, second.tlaValue, third.tlaValue, fourth.tlaValue]) }
  public static var defaultValue: Self { Self() }

  @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool {
    First._formallyEqual(lhs.first, rhs.first) && Second._formallyEqual(lhs.second, rhs.second)
      && Third._formallyEqual(lhs.third, rhs.third) && Fourth._formallyEqual(lhs.fourth, rhs.fourth)
  }

  @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
    _FormalHash.tuple(count: 4, into: &hasher)
    First._formalHash(value.first, into: &hasher)
    Second._formalHash(value.second, into: &hasher)
    Third._formalHash(value.third, into: &hasher)
    Fourth._formalHash(value.fourth, into: &hasher)
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    sourceValuesEqual(lhs.first, rhs.first) && sourceValuesEqual(lhs.second, rhs.second)
      && sourceValuesEqual(lhs.third, rhs.third) && sourceValuesEqual(lhs.fourth, rhs.fourth)
  }

  public func hash(into hasher: inout Hasher) { Self._formalHash(self, into: &hasher) }

  public static func literal(_ first: First, _ second: Second, _ third: Third, _ fourth: Fourth) -> Expr<Self> {
    Expr(.tupleLiteral([first.stateExpr, second.stateExpr, third.stateExpr, fourth.stateExpr]))
  }

  public static func literal(
    _ first: some TypedExpression<First>, _ second: some TypedExpression<Second>,
    _ third: some TypedExpression<Third>, _ fourth: some TypedExpression<Fourth>
  ) -> Expr<Self> {
    Expr(.tupleLiteral([first.stateExpr, second.stateExpr, third.stateExpr, fourth.stateExpr]))
  }
}

extension Quadruple: FormalTupleValue {}

extension Quadruple: _SourceValueEquality {
  package func sourceEquals(_ other: Self) -> Bool { self == other }
}

/// A typed five-member TLA+ tuple with independently typed positions.
public struct Quintuple<First: TLAValueType, Second: TLAValueType, Third: TLAValueType,
    Fourth: TLAValueType, Fifth: TLAValueType>: TLAValueType, Hashable, Sendable {
  public static var formalValueShape: FormalValueShape {
    .tuple([First.formalValueShape, Second.formalValueShape, Third.formalValueShape,
            Fourth.formalValueShape, Fifth.formalValueShape])
  }
  public let first: First
  public let second: Second
  public let third: Third
  public let fourth: Fourth
  public let fifth: Fifth

  public init(first: First = .defaultValue, second: Second = .defaultValue,
              third: Third = .defaultValue, fourth: Fourth = .defaultValue,
              fifth: Fifth = .defaultValue) {
    self.first = first
    self.second = second
    self.third = third
    self.fourth = fourth
    self.fifth = fifth
  }

  public init?(formalValue: TLAValue) {
    guard case .tuple(let values) = formalValue, values.count == 5,
          let first = First(formalValue: values[0]),
          let second = Second(formalValue: values[1]),
          let third = Third(formalValue: values[2]),
          let fourth = Fourth(formalValue: values[3]),
          let fifth = Fifth(formalValue: values[4]),
          first.sourceIssue == nil, second.sourceIssue == nil, third.sourceIssue == nil,
          fourth.sourceIssue == nil, fifth.sourceIssue == nil else { return nil }
    self.init(first: first, second: second, third: third, fourth: fourth, fifth: fifth)
  }

  public var sourceIssue: SourceModelIssue? {
    first.sourceIssue ?? second.sourceIssue ?? third.sourceIssue ?? fourth.sourceIssue ?? fifth.sourceIssue
  }
  public var tlaValue: TLAValue {
    .tuple([first.tlaValue, second.tlaValue, third.tlaValue, fourth.tlaValue, fifth.tlaValue])
  }

  @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool {
    First._formallyEqual(lhs.first, rhs.first) && Second._formallyEqual(lhs.second, rhs.second)
      && Third._formallyEqual(lhs.third, rhs.third) && Fourth._formallyEqual(lhs.fourth, rhs.fourth)
      && Fifth._formallyEqual(lhs.fifth, rhs.fifth)
  }

  @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
    _FormalHash.tuple(count: 5, into: &hasher)
    First._formalHash(value.first, into: &hasher)
    Second._formalHash(value.second, into: &hasher)
    Third._formalHash(value.third, into: &hasher)
    Fourth._formalHash(value.fourth, into: &hasher)
    Fifth._formalHash(value.fifth, into: &hasher)
  }
  public static var defaultValue: Self { Self() }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    sourceValuesEqual(lhs.first, rhs.first) && sourceValuesEqual(lhs.second, rhs.second)
      && sourceValuesEqual(lhs.third, rhs.third) && sourceValuesEqual(lhs.fourth, rhs.fourth)
      && sourceValuesEqual(lhs.fifth, rhs.fifth)
  }

  public func hash(into hasher: inout Hasher) { Self._formalHash(self, into: &hasher) }

  public static func literal(_ first: First, _ second: Second, _ third: Third,
    _ fourth: Fourth, _ fifth: Fifth) -> Expr<Self> {
    Expr(.tupleLiteral([first.stateExpr, second.stateExpr, third.stateExpr,
                        fourth.stateExpr, fifth.stateExpr]))
  }

  public static func literal(_ first: some TypedExpression<First>, _ second: some TypedExpression<Second>,
    _ third: some TypedExpression<Third>, _ fourth: some TypedExpression<Fourth>,
    _ fifth: some TypedExpression<Fifth>) -> Expr<Self> {
    Expr(.tupleLiteral([first.stateExpr, second.stateExpr, third.stateExpr,
                        fourth.stateExpr, fifth.stateExpr]))
  }
}

extension Quintuple: FormalTupleValue {}

extension Quintuple: _SourceValueEquality {
  package func sourceEquals(_ other: Self) -> Bool { self == other }
}

/// A finite formal sequence whose first element is at index zero.
///
/// TLA+ represents this value as a function with domain `0..<(count)` for
/// source algorithms that use `ZSequences`.
public struct ZeroBasedSequence<Value: TLAValueType>: TLAValueType, Hashable, Sendable {
  @_documentation(visibility: internal)
  public private(set) var _indexedValues: [Int: Value]

  public init() { _indexedValues = [:] }

  /// A function from integers that generated code computes with; its keys need not be `0..<count` until
  /// it is stored in an authored field, which checks them with `_checkingOffsets()`.
  @_documentation(visibility: internal)
  public init(_function values: [Int: Value]) { _indexedValues = values }

  /// This value, when its keys are exactly `0..<count`. Generated code checks a value it stores.
  @_documentation(visibility: internal)
  public func _checkingOffsets() throws -> Self {
    guard _indexedValues.keys.allSatisfy({ (0..<_indexedValues.count).contains($0) }) else {
      throw TLAStateProjectionDiagnostic.invalidValue(path: "ZeroBasedSequence requires keys 0..<count")
    }
    return self
  }

  @_documentation(visibility: internal)
  public init(_validatingOffsets values: [Int: Value]) throws {
    self = try Self(_function: values)._checkingOffsets()
  }

  public init?(formalValue: TLAValue) {
    if CompiledValue(formal: formalValue).formallyEquals(.tuple([])) {
      self.init()
      return
    }
    guard case .function(let values) = formalValue else { return nil }
    var decoded: [Int: Value] = [:]
    for (key, value) in values {
      guard case .int(let index) = key, let element = Value(formalValue: value),
            element.preservesFormalValue(value) else { return nil }
      decoded[index] = element
    }
    try? self.init(_validatingOffsets: decoded)
  }

  public var tlaValue: TLAValue {
    .function(Dictionary(uniqueKeysWithValues: _indexedValues.map { (.int($0.key), $0.value.tlaValue) }))
  }
  public static var defaultValue: Self { Self() }
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.tlaValue == rhs.tlaValue }
  public func hash(into hasher: inout Hasher) { hasher.combine(tlaValue) }

  public var count: Int { _indexedValues.count }

  public func element(at index: Int) -> Value? {
    _indexedValues[index]
  }

  /// Creates a zero-based formal sequence from values in formal order.
  public static func literal() -> Expr<Self> {
    Expr(.value(.function([:])))
  }

  public static func literal(_ elements: Value...) -> Expr<Self> {
    literal(elements.map(\.stateExpr))
  }

  public static func literal(_ elements: any TypedExpression<Value>...) -> Expr<Self> {
    literal(elements.map(\.stateExpr))
  }

  /// Creates a zero-based formal sequence with the supplied formal length.
  ///
  /// The length and value may depend on earlier formal state. No application
  /// code executes when the sequence is built.
  public static func filled(
    length: some TypedExpression<Int>,
    with value: some TypedExpression<Value>
  ) -> Expr<Self> {
    Expr(formalZeroBasedSequence(length: length.stateExpr, repeating: value.stateExpr))
  }

  public static func filled(length: some TypedExpression<Int>, with value: Value) -> Expr<Self> {
    filled(length: length, with: value.expr)
  }

  private static func literal(_ elements: [StateExpr]) -> Expr<Self> {
    Expr(formalZeroBasedSequence(elements))
  }
}

// The function storage generated code computes with when the model stores this type.
//
// A model can only make a sequence whose keys are `0..<count`: it starts empty or is built with `init(count:_:)`,
// and it changes only the value at an offset it already has. There is no dictionary literal, subscript setter,
// `updateValue` or `removeValue`, because each of those can leave a gap that TLA+'s `ZSequences` has no value for.
extension ZeroBasedSequence: Sequence, _NativeFunctionStorage, _NativeFiniteFunction where Value: Hashable {
  public typealias Key = Int
  public typealias KeySet = Set<Int>
  public typealias Element = (key: Int, value: Value)
  public typealias Iterator = Dictionary<Int, Value>.Iterator

  @inlinable public func makeIterator() -> Iterator { _indexedValues.makeIterator() }

  /// The sequence of `elements`, the first at offset 0.
  public init(_ elements: [Value]) {
    self.init(_function: Dictionary(uniqueKeysWithValues: elements.enumerated().map { ($0.offset, $0.element) }))
  }

  /// The sequence of `count` elements whose element at offset `i` is `element(i)`.
  public init(count: Int, _ element: (Int) throws -> Value) rethrows {
    var values: [Int: Value] = [:]
    for offset in 0..<count { values[offset] = try element(offset) }
    self.init(_function: values)
  }

  /// Generated code's constructor, which may compute a function with any keys; a stored one is checked.
  @_documentation(visibility: internal)
  public init<S: Sequence>(_uniqueKeysWithValues entries: S) where S.Element == (Int, Value) {
    self.init(_function: Dictionary(uniqueKeysWithValues: entries))
  }
  public var isEmpty: Bool { _indexedValues.isEmpty }
  public var keys: Dictionary<Int, Value>.Keys { _indexedValues.keys }
  public var values: Dictionary<Int, Value>.Values { _indexedValues.values }
  public subscript(key: Int) -> Value? { _indexedValues[key] }
  /// Replaces the element at `offset`; an offset the sequence does not have leaves it unchanged.
  public mutating func replaceValue(_ value: Value, forKey offset: Int) {
    if let index = _indexedValues.index(forKey: offset) { _indexedValues.values[index] = value }
  }

  @_documentation(visibility: internal)
  public subscript(_storage key: Int) -> Value? {
    get { _indexedValues[key] }
    set { _indexedValues[key] = newValue }
  }
  @_documentation(visibility: internal)
  @discardableResult
  public mutating func _updateValue(_ value: Value, forKey key: Int) -> Value? {
    _indexedValues.updateValue(value, forKey: key)
  }
}

public protocol FormalZeroBasedSequenceValue: TLAValueType {}
extension ZeroBasedSequence: FormalZeroBasedSequenceValue {}

/// Builds a one-based sequence by evaluating a typed expression at each index.
///
/// The generated TLA+ is `[i \in 1..length |-> body]`; the native value is an
/// array in that same index order.
public func SequenceMapping<Value: TLAValueType, Result: TypedExpression<Value>>(
  length: some TypedExpression<Int>,
  file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
  _ body: (WithValue<Int>) -> Result
) -> Expr<[Value]> {
  let binder = generatedBinderName(file: file, line: line, column: column)
  let mapping = StateExpr.functionLiteral(
    .integerRange(.int(1), length.stateExpr), binder,
    body(WithValue(expression: .variable(binder))).stateExpr)
  return Expr(.sequenceFromFunction(mapping))
}

/// All finite sequences over the element domain, with no length bound.
public func Sequences<Domain: FormalSetValue>(
  of elements: some TypedExpression<Domain>
) -> Expr<SetExpr<[Domain.Element]>> {
  Expr(.sequenceSet(elements.stateExpr))
}

/// Creates a finite formal set of sequences for model checking.
///
/// `Sequences(of:lengths:)` is the bounded authoring form of TLA+ `Seq(S)`.
/// The element domain and every permitted length are explicit, so the result
/// remains finite and can be explored by the checker and TLC.
// swiftlint:disable:next identifier_name
public func Sequences<Domain: FormalSetValue>(
  of elements: some TypedExpression<Domain>,
  lengths: ClosedRange<Int>
) -> Expr<SetExpr<[Domain.Element]>> {
  Expr(formalSequenceDomain(elements: elements.stateExpr, lengths: lengths, kind: .sequences))
}

public func Sequences<Domain: FormalSetValue, Lengths: FormalSetValue>(
  of elements: some TypedExpression<Domain>,
  lengths: some TypedExpression<Lengths>
) -> Expr<SetExpr<[Domain.Element]>> where Lengths.Element == Int {
  Expr(formalSequenceDomain(elements: elements.stateExpr, lengths: lengths.stateExpr, kind: .sequences))
}

/// Creates a finite formal set of zero-based sequences for model checking.
///
/// This is the bounded form of a `ZSeq(S)` input domain. The returned values
/// have function domains `0..<(length)`, so indexing at zero stays formal.
public func ZeroBasedSequences<Domain: FormalSetValue>(
  of elements: some TypedExpression<Domain>,
  lengths: ClosedRange<Int>
) -> Expr<SetExpr<ZeroBasedSequence<Domain.Element>>> {
  Expr(formalSequenceDomain(elements: elements.stateExpr, lengths: lengths, kind: .zeroBased))
}

public func ZeroBasedSequences<Domain: FormalSetValue, Lengths: FormalSetValue>(
  of elements: some TypedExpression<Domain>,
  lengths: some TypedExpression<Lengths>
) -> Expr<SetExpr<ZeroBasedSequence<Domain.Element>>> where Lengths.Element == Int {
  Expr(formalSequenceDomain(elements: elements.stateExpr, lengths: lengths.stateExpr, kind: .zeroBased))
}

/// Creates a finite formal set of nondecreasing integer sequences.
///
/// This is the bounded model-checking form of a sorted `Seq(Values)` domain.
/// Use it when sortedness is a declared input assumption, as in binary search.
// swiftlint:disable:next identifier_name
public func SortedSequences<Domain: FormalSetValue>(
  of elements: some TypedExpression<Domain>,
  lengths: ClosedRange<Int>
) -> Expr<SetExpr<[Int]>> where Domain.Element == Int {
  Expr(formalSequenceDomain(elements: elements.stateExpr, lengths: lengths, kind: .sorted))
}

public func SortedSequences<Domain: FormalSetValue, Lengths: FormalSetValue>(
  of elements: some TypedExpression<Domain>,
  lengths: some TypedExpression<Lengths>
) -> Expr<SetExpr<[Int]>> where Domain.Element == Int, Lengths.Element == Int {
  Expr(formalSequenceDomain(elements: elements.stateExpr, lengths: lengths.stateExpr, kind: .sorted))
}

package enum BoundedSequenceKind: String {
  case sequences = "Sequences"
  case zeroBased = "ZeroBasedSequences"
  case sorted = "SortedSequences"
}

package func formalSequenceDomain(
  elements: StateExpr, lengths: ClosedRange<Int>, kind: BoundedSequenceKind
) -> StateExpr {
  guard lengths.lowerBound >= 0 else {
    return .sourceIssue(.negativeSequenceLength(operation: kind.rawValue, lowerBound: lengths.lowerBound))
  }
  return formalSequenceDomain(elements: elements,
    lengths: .integerRange(.int(lengths.lowerBound), .int(lengths.upperBound)), kind: kind)
}

/// Keeps both domains symbolic. Concatenation with the empty sequence gives
/// one-indexed functions their checked native array representation.
package func formalSequenceDomain(
  elements: StateExpr, lengths: StateExpr, kind: BoundedSequenceKind
) -> StateExpr {
  let freeNames = elements.freeVariableNames.union(lengths.freeVariableNames)
  let lengthsName = StateExpr.freshBoundName("__sequenceLengths", avoiding: freeNames)
  let lengthName = StateExpr.freshBoundName("__sequenceLength", avoiding: freeNames)
  let sequenceName = StateExpr.freshBoundName("__sequenceValue", avoiding: freeNames)
  let indexName = StateExpr.freshBoundName("__sequenceIndex", avoiding: freeNames)
  let length = StateExpr.variable(lengthName)
  let sequence = StateExpr.variable(sequenceName)
  let index = StateExpr.variable(indexName)
  let indices = StateExpr.integerRange(.int(kind == .zeroBased ? 0 : 1),
    kind == .zeroBased ? .subtract(length, .int(1)) : length)
  var domain = StateExpr.functionSet(indices, elements)
  if kind != .zeroBased {
    domain = .setMap(.tupleConcatenate(.tupleLiteral([]), sequence), sequenceName, domain)
  }
  if kind == .sorted {
    domain = .setFilter(domain, sequenceName,
      .forAll(.integerRange(.int(1), .subtract(.tupleLength(sequence), .int(1))), indexName,
        .lessOrEqual(.tupleDynamicAccess(sequence, index),
          .tupleDynamicAccess(sequence, .add(index, .int(1))))))
  }
  let source = StateExpr.variable(lengthsName)
  let valid = StateExpr.forAll(source, lengthName, .greaterOrEqual(length, .int(0)))
  let sequences = StateExpr.unionAll(.setMap(domain, lengthName, source))
  return .letValue(lengthsName, lengths, .caseExpr([valid, sequences], nil))
}

package func formalZeroBasedSequence(length: StateExpr, repeating value: StateExpr) -> StateExpr {
  let index = StateExpr.freshBoundName("__zeroBasedSequenceIndex", avoiding: value.freeVariableNames)
  return .functionLiteral(.integerRange(.int(0), .subtract(length, .int(1))), index, value)
}

/// The index domain guarantees that exactly one CASE branch matches.
package func formalZeroBasedSequence(_ elements: [StateExpr]) -> StateExpr {
  guard !elements.isEmpty else { return .value(.function([:])) }
  let index = StateExpr.freshBoundName("__zeroBasedSequenceIndex",
    avoiding: elements.reduce(into: Set<String>()) { $0.formUnion($1.freeVariableNames) })
  let branches = elements.enumerated().flatMap { offset, element in
    [StateExpr.equal(.variable(index), .int(offset)), element]
  }
  return .functionLiteral(
    .setLiteral(elements.indices.map { .int($0) }), index, .caseExpr(branches, nil))
}

extension TypedExpression where ExpressionValue: FormalSetValue {
  /// Returns the formal union of two typed sets.
  public func union<Other: FormalSetValue>(
    _ other: some TypedExpression<Other>
  ) -> Expr<ExpressionValue> where Other.Element == ExpressionValue.Element {
    Expr(.union(stateExpr, other.stateExpr))
  }

  public func subtracting<Other: FormalSetValue>(
    _ other: some TypedExpression<Other>
  ) -> Expr<ExpressionValue> where Other.Element == ExpressionValue.Element {
    Expr(.setDifference(stateExpr, other.stateExpr))
  }

  public func inserting(_ element: some TypedExpression<ExpressionValue.Element>) -> Expr<ExpressionValue> {
    Expr(.union(stateExpr, .setLiteral([element.stateExpr])))
  }

  public func inserting(_ element: ExpressionValue.Element) -> Expr<ExpressionValue> {
    inserting(element.expr)
  }

  public func removing(_ element: some TypedExpression<ExpressionValue.Element>) -> Expr<ExpressionValue> {
    Expr(.setDifference(stateExpr, .setLiteral([element.stateExpr])))
  }

  public func contains(_ element: some TypedExpression<ExpressionValue.Element>) -> Expr<Bool> {
    Expr(.in(element.stateExpr, stateExpr))
  }

  public func contains(_ element: ExpressionValue.Element) -> Expr<Bool> {
    contains(element.expr)
  }

}

package func formalSequenceContains(_ sequence: StateExpr, _ element: StateExpr) -> StateExpr {
  let names = sequence.freeVariableNames.union(element.freeVariableNames)
  let values = StateExpr.freshBoundName("__sequence", avoiding: names)
  let sought = StateExpr.freshBoundName("__element", avoiding: names)
  let index = StateExpr.freshBoundName("__index", avoiding: names)
  let positions = StateExpr.integerRange(.int(1), .tupleLength(.variable(values)))
  let match = StateExpr.equal(.tupleDynamicAccess(.variable(values), .variable(index)), .variable(sought))
  // Singleton domains evaluate the receiver, then the argument, even for an empty sequence.
  return .exists(.setLiteral([sequence]), values,
    .exists(.setLiteral([element]), sought, .exists(positions, index, match)))
}

package enum SequenceTraversal { case allSatisfy, contains, map }

package func formalSequenceTraversal(_ operation: SequenceTraversal, _ sequence: StateExpr, parameter: String, body: StateExpr) -> StateExpr {
  let names = sequence.freeVariableNames.union(body.freeVariableNames).union([parameter])
  let receiver = StateExpr.freshBoundName("__sequence", avoiding: names)
  let index = StateExpr.freshBoundName("__index", avoiding: names)
  let positions = StateExpr.integerRange(.int(1), .tupleLength(.variable(receiver)))
  let element = StateExpr.tupleDynamicAccess(.variable(receiver), .variable(index))
  let bound = StateExpr.letValue(parameter, element, body)
  let result: StateExpr
  switch operation {
  case .allSatisfy: result = .forAll(positions, index, bound)
  case .contains: result = .exists(positions, index, bound)
  case .map: result = .sequenceFromFunction(.functionLiteral(positions, index, bound))
  }
  return .letValue(receiver, sequence, result)
}

extension TypedExpression where ExpressionValue: FormalSequenceValue {
  /// Tests the elements of this sequence. An empty sequence satisfies every predicate.
  @_disfavoredOverload
  public func allSatisfy<Predicate: TypedExpression<Bool>>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<Bool> {
    sequenceQuantifier(.allSatisfy, parameter: generatedBinderName(file: file, line: line, column: column), predicate)
  }

  /// Searches in sequence order, stopping at the first match.
  @_disfavoredOverload
  public func contains<Predicate: TypedExpression<Bool>>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    where predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<Bool> {
    sequenceQuantifier(.contains, parameter: generatedBinderName(file: file, line: line, column: column), predicate)
  }

  private func sequenceQuantifier<Predicate: TypedExpression<Bool>>(
    _ operation: SequenceTraversal, parameter: String, _ predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<Bool> {
    let element = WithValue<ExpressionValue.Element>(expression: .variable(parameter))
    return Expr(formalSequenceTraversal(operation, stateExpr, parameter: parameter, body: predicate(element).stateExpr))
  }

  @_disfavoredOverload
  public func contains(_ element: some TypedExpression<ExpressionValue.Element>) -> Expr<Bool> {
    Expr(formalSequenceContains(stateExpr, element.stateExpr))
  }

  @_disfavoredOverload
  public func contains(_ element: ExpressionValue.Element) -> Expr<Bool> {
    contains(element.expr)
  }

  public func prepending(_ element: some TypedExpression<ExpressionValue.Element>) -> Expr<ExpressionValue> {
    Expr(.tupleConcatenate(.tupleLiteral([element.stateExpr]), stateExpr))
  }

  public func prepending(_ element: ExpressionValue.Element) -> Expr<ExpressionValue> {
    prepending(element.expr)
  }

  public func appending(_ element: some TypedExpression<ExpressionValue.Element>) -> Expr<ExpressionValue> {
    Expr(.tupleAppend(stateExpr, element.stateExpr))
  }

  public func appending(_ element: ExpressionValue.Element) -> Expr<ExpressionValue> {
    appending(element.expr)
  }

  /// Concatenates two formal one-based sequences.
  ///
  /// The right side may be a finite function selected by `CHOOSE`; TLA+
  /// defines that function as a sequence when its domain is `1..n`.
  public func concatenating(
    _ other: some TypedExpression<ExpressionValue>
  ) -> Expr<ExpressionValue> {
    Expr(.tupleConcatenate(stateExpr, other.stateExpr))
  }

  public func removing(at index: some TypedExpression<Int>) -> Expr<ExpressionValue> {
    Expr(.tupleRemoving(stateExpr, index.stateExpr))
  }

  /// Returns the first `length` members in formal sequence order.
  public func prefix(length: some TypedExpression<Int>) -> Expr<ExpressionValue> {
    Expr(.tuplePrefix(stateExpr, length.stateExpr))
  }

  public func at(_ index: Int) -> Expr<ExpressionValue.Element> {
    Expr(.tupleAccess(stateExpr, index))
  }

  /// Reads a formal sequence at a one-based formal index.
  @_disfavoredOverload
  public subscript(_ index: some TypedExpression<Int>) -> Expr<ExpressionValue.Element> {
    Expr(.tupleDynamicAccess(stateExpr, index.stateExpr))
  }
}

extension TypedExpression {
  @_disfavoredOverload
  public subscript(
    _ index: ExpressionValue.Key
  ) -> Expr<ExpressionValue.Value> where ExpressionValue: FormalDictionaryValue {
    self[index.expr]
  }

  @_disfavoredOverload
  public subscript(
    _ index: some TypedExpression<ExpressionValue.Key>
  ) -> Expr<ExpressionValue.Value> where ExpressionValue: FormalDictionaryValue {
    Expr(.functionApply(stateExpr, index.stateExpr))
  }

  @_disfavoredOverload
  public subscript<Domain: FiniteTLAValueDomain, Range: TLAValueType>(_ index: Domain) -> Expr<
    Range
  > where ExpressionValue == Function<Domain, Range> {
    Expr<Range>(.functionApply(stateExpr, finiteDomainIndex(index)))
  }

  @_disfavoredOverload
  public subscript<Domain: FiniteTLAValueDomain, Range: TLAValueType>(_ index: some TypedExpression<Domain>) -> Expr<
    Range
  > where ExpressionValue == Function<Domain, Range> {
    Expr<Range>(.functionApply(stateExpr, index.stateExpr))
  }

  public subscript<Domain: FiniteTLAValueDomain, Range: TLAValueType>(_ index: Domain) -> Expr<
    Range
  > where ExpressionValue == PartialFunction<Domain, Range> {
    Expr<Range>(.functionApply(stateExpr, finiteDomainIndex(index)))
  }

  public subscript<Domain: FiniteTLAValueDomain, Range: TLAValueType>(_ index: some TypedExpression<Domain>) -> Expr<
    Range
  > where ExpressionValue == PartialFunction<Domain, Range> {
    Expr<Range>(.functionApply(stateExpr, index.stateExpr))
  }

  public func updating<Domain: FiniteTLAValueDomain, Range: TLAValueType>(
    _ index: Domain, to value: some TypedExpression<Range>
  ) -> Expr<Function<Domain, Range>> where ExpressionValue == Function<Domain, Range> {
    Expr<Function<Domain, Range>>(.except(stateExpr, finiteDomainIndex(index), value.stateExpr))
  }

  public func updating<Domain: FiniteTLAValueDomain, Range: TLAValueType>(
    _ index: Domain, to value: Range
  ) -> Expr<Function<Domain, Range>> where ExpressionValue == Function<Domain, Range> {
    updating(index, to: value.expr)
  }

  public func updating<Domain: FiniteTLAValueDomain, Range: TLAValueType, Update: TypedExpression<Range>>(
    _ index: Domain, _ update: (Expr<Range>) -> Update
  ) -> Expr<Function<Domain, Range>> where ExpressionValue == Function<Domain, Range> {
    let selected = self[index]
    return Expr<Function<Domain, Range>>(
      .except(stateExpr, finiteDomainIndex(index), update(selected).stateExpr))
  }

  public func updating<Domain: FiniteTLAValueDomain, Range: TLAValueType>(
    _ index: some TypedExpression<Domain>, to value: some TypedExpression<Range>
  ) -> Expr<Function<Domain, Range>> where ExpressionValue == Function<Domain, Range> {
    Expr<Function<Domain, Range>>(.except(stateExpr, index.stateExpr, value.stateExpr))
  }

  public func updating<Domain: FiniteTLAValueDomain, Range: TLAValueType>(
    _ index: some TypedExpression<Domain>, to value: Range
  ) -> Expr<Function<Domain, Range>> where ExpressionValue == Function<Domain, Range> {
    updating(index, to: value.expr)
  }

  public func updating<Domain: FiniteTLAValueDomain, Range: TLAValueType, Update: TypedExpression<Range>>(
    _ index: some TypedExpression<Domain>, _ update: (Expr<Range>) -> Update
  ) -> Expr<Function<Domain, Range>> where ExpressionValue == Function<Domain, Range> {
    Expr<Function<Domain, Range>>(
      .except(stateExpr, index.stateExpr, update(Expr<Range>(.functionApply(stateExpr, index.stateExpr))).stateExpr))
  }

  public func overriding<Domain: FiniteTLAValueDomain, Range: TLAValueType>(
    _ index: Domain, with value: some TypedExpression<Range>
  ) -> Expr<PartialFunction<Domain, Range>> where ExpressionValue == PartialFunction<Domain, Range> {
    Expr(.partialFunctionOverriding(stateExpr, key: finiteDomainIndex(index), value: value.stateExpr))
  }

  public func overriding<Domain: FiniteTLAValueDomain, Range: TLAValueType>(
    _ index: Domain, with value: Range
  ) -> Expr<PartialFunction<Domain, Range>> where ExpressionValue == PartialFunction<Domain, Range> {
    overriding(index, with: value.expr)
  }

  public func overriding<Domain: FiniteTLAValueDomain, Range: TLAValueType>(
    _ index: some TypedExpression<Domain>, with value: some TypedExpression<Range>
  ) -> Expr<PartialFunction<Domain, Range>> where ExpressionValue == PartialFunction<Domain, Range> {
    Expr(.partialFunctionOverriding(stateExpr, key: index.stateExpr, value: value.stateExpr))
  }

  public func removing<Element: TLAValueType>(_ element: Element) -> Expr<SetExpr<Element>>
  where ExpressionValue == SetExpr<Element> {
    Expr(.setDifference(stateExpr, .setLiteral([element.stateExpr])))
  }

  public func overriding<Domain: FiniteTLAValueDomain, Range: TLAValueType>(
    _ index: some TypedExpression<Domain>, with value: Range
  ) -> Expr<PartialFunction<Domain, Range>> where ExpressionValue == PartialFunction<Domain, Range> {
    overriding(index, with: value.expr)
  }
}

/// The formal integer domain starting at the lower bound and excluding the upper bound.
@_disfavoredOverload
public func ..< (lower: some TypedExpression<Int>, upper: some TypedExpression<Int>) -> Expr<Set<Int>> {
  Expr(formalHalfOpenRange(lower.stateExpr, upper.stateExpr))
}

package func formalHalfOpenRange(_ lower: StateExpr, _ upper: StateExpr) -> StateExpr {
  let names = lower.freeVariableNames.union(upper.freeVariableNames)
  let first = StateExpr.freshBoundName("__rangeStart", avoiding: names)
  let end = StateExpr.freshBoundName("__rangeEnd", avoiding: names)
  // Evaluate both endpoints once. Only a nonempty domain needs a predecessor.
  return .letValue(first, lower, .letValue(end, upper,
    .ifThenElse(.lessThan(.variable(first), .variable(end)),
      .integerRange(.variable(first), .subtract(.variable(end), .int(1))),
      .integerRange(.int(1), .int(0)))))
}

/// A bounded, inclusive TLA+ integer set whose endpoints can depend on state.
public func IntRange(
  _ lower: some TypedExpression<Int>,
  through upper: some TypedExpression<Int>
) -> Expr<Set<Int>> {
  Expr<Set<Int>>(.integerRange(lower.stateExpr, upper.stateExpr))
}

public func IntRange(_ lower: Int, through upper: some TypedExpression<Int>) -> Expr<Set<Int>> {
  IntRange(Expr(lower), through: upper)
}

public func IntRange(_ lower: some TypedExpression<Int>, through upper: Int) -> Expr<Set<Int>> {
  IntRange(lower, through: Expr(upper))
}

public func IntRange(_ lower: Int, through upper: Int) -> Expr<Set<Int>> {
  IntRange(Expr(lower), through: Expr(upper))
}

extension TypedExpression where ExpressionValue: FormalSetValue {
  /// Tests the predicate for every member of this formal set, including the empty-set case.
  public func allSatisfy<Predicate: TypedExpression<Bool>>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<Bool> {
    ForAll(in: self, file: file, line: line, column: column, where: predicate)
  }

  /// Tests whether any member of this set satisfies the predicate.
  public func contains<Predicate: TypedExpression<Bool>>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    where predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<Bool> {
    Exists(in: self, file: file, line: line, column: column, where: predicate)
  }

  /// Returns the set of members that satisfy the predicate.
  public func filter<Predicate: TypedExpression<Bool>>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<ExpressionValue> {
    filtering(file: file, line: line, column: column, predicate)
  }

  /// Selects formal set members that satisfy `predicate`.
  public func filtering<Predicate: TypedExpression<Bool>>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<ExpressionValue> {
    let binding = generatedBinderName(file: file, line: line, column: column)
    let element = WithValue<ExpressionValue.Element>(expression: .variable(binding))
    return Expr(.setFilter(stateExpr, binding, predicate(element).stateExpr))
  }

  /// Maps every formal set member through a typed formal expression.
  public func mapping<Result: TypedExpression>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ transform: (WithValue<ExpressionValue.Element>) -> Result
  ) -> Expr<Set<Result.ExpressionValue>> where Result.ExpressionValue: Hashable {
    let binding = generatedBinderName(file: file, line: line, column: column)
    let element = WithValue<ExpressionValue.Element>(expression: .variable(binding))
    return Expr<Set<Result.ExpressionValue>>(.setMap(transform(element).stateExpr, binding, stateExpr))
  }

  /// Unions the formal sets produced by a typed expression for each member.
  public func flatMapping<Result: TypedExpression>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ transform: (WithValue<ExpressionValue.Element>) -> Result
  ) -> Expr<Result.ExpressionValue> where Result.ExpressionValue: FormalSetValue {
    let binding = generatedBinderName(file: file, line: line, column: column)
    let element = WithValue<ExpressionValue.Element>(expression: .variable(binding))
    return Expr(.unionAll(.setMap(transform(element).stateExpr, binding, stateExpr)))
  }
}

extension TypedExpression where ExpressionValue: FormalTupleValue {
  public func first<First: TLAValueType, Second: TLAValueType>() -> Expr<First>
  where ExpressionValue == Pair<First, Second> {
    Expr<First>(.tupleAccess(stateExpr, 1))
  }

  public func second<First: TLAValueType, Second: TLAValueType>() -> Expr<Second>
  where ExpressionValue == Pair<First, Second> {
    Expr<Second>(.tupleAccess(stateExpr, 2))
  }

  public func first<First: TLAValueType, Second: TLAValueType, Third: TLAValueType>() -> Expr<First>
  where ExpressionValue == Triple<First, Second, Third> {
    Expr<First>(.tupleAccess(stateExpr, 1))
  }

  public func second<First: TLAValueType, Second: TLAValueType, Third: TLAValueType>() -> Expr<Second>
  where ExpressionValue == Triple<First, Second, Third> {
    Expr<Second>(.tupleAccess(stateExpr, 2))
  }

  public func third<First: TLAValueType, Second: TLAValueType, Third: TLAValueType>() -> Expr<Third>
  where ExpressionValue == Triple<First, Second, Third> {
    Expr<Third>(.tupleAccess(stateExpr, 3))
  }

  public func first<First: TLAValueType, Second: TLAValueType, Third: TLAValueType, Fourth: TLAValueType>() -> Expr<First>
  where ExpressionValue == Quadruple<First, Second, Third, Fourth> {
    Expr<First>(.tupleAccess(stateExpr, 1))
  }

  public func second<First: TLAValueType, Second: TLAValueType, Third: TLAValueType, Fourth: TLAValueType>() -> Expr<Second>
  where ExpressionValue == Quadruple<First, Second, Third, Fourth> {
    Expr<Second>(.tupleAccess(stateExpr, 2))
  }

  public func third<First: TLAValueType, Second: TLAValueType, Third: TLAValueType, Fourth: TLAValueType>() -> Expr<Third>
  where ExpressionValue == Quadruple<First, Second, Third, Fourth> {
    Expr<Third>(.tupleAccess(stateExpr, 3))
  }

  public func fourth<First: TLAValueType, Second: TLAValueType, Third: TLAValueType, Fourth: TLAValueType>() -> Expr<Fourth>
  where ExpressionValue == Quadruple<First, Second, Third, Fourth> {
    Expr<Fourth>(.tupleAccess(stateExpr, 4))
  }

  public func first<First: TLAValueType, Second: TLAValueType, Third: TLAValueType,
    Fourth: TLAValueType, Fifth: TLAValueType>() -> Expr<First>
  where ExpressionValue == Quintuple<First, Second, Third, Fourth, Fifth> {
    Expr<First>(.tupleAccess(stateExpr, 1))
  }

  public func second<First: TLAValueType, Second: TLAValueType, Third: TLAValueType,
    Fourth: TLAValueType, Fifth: TLAValueType>() -> Expr<Second>
  where ExpressionValue == Quintuple<First, Second, Third, Fourth, Fifth> {
    Expr<Second>(.tupleAccess(stateExpr, 2))
  }

  public func third<First: TLAValueType, Second: TLAValueType, Third: TLAValueType,
    Fourth: TLAValueType, Fifth: TLAValueType>() -> Expr<Third>
  where ExpressionValue == Quintuple<First, Second, Third, Fourth, Fifth> {
    Expr<Third>(.tupleAccess(stateExpr, 3))
  }

  public func fourth<First: TLAValueType, Second: TLAValueType, Third: TLAValueType,
    Fourth: TLAValueType, Fifth: TLAValueType>() -> Expr<Fourth>
  where ExpressionValue == Quintuple<First, Second, Third, Fourth, Fifth> {
    Expr<Fourth>(.tupleAccess(stateExpr, 4))
  }

  public func fifth<First: TLAValueType, Second: TLAValueType, Third: TLAValueType,
    Fourth: TLAValueType, Fifth: TLAValueType>() -> Expr<Fifth>
  where ExpressionValue == Quintuple<First, Second, Third, Fourth, Fifth> {
    Expr<Fifth>(.tupleAccess(stateExpr, 5))
  }

  @_disfavoredOverload
  public var count: Expr<Int> {
    Expr<Int>(.tupleLength(stateExpr))
  }
}

extension TypedExpression where ExpressionValue: FormalSequenceValue {
  @_disfavoredOverload
  public var isEmpty: Expr<Bool> { count == 0 }

  public func head() -> Expr<ExpressionValue.Element> {
    Expr(.tupleHead(stateExpr))
  }

  public func tail() -> Expr<ExpressionValue> {
    Expr(.tupleTail(stateExpr))
  }
}

extension TypedExpression where ExpressionValue: FormalSequenceValue {
  /// Transforms every element in sequence order.
  @_disfavoredOverload
  public func map<Result: TypedExpression>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ transform: (WithValue<ExpressionValue.Element>) -> Result
  ) -> Expr<[Result.ExpressionValue]> {
    let parameter = generatedBinderName(file: file, line: line, column: column)
    let element = WithValue<ExpressionValue.Element>(expression: .variable(parameter))
    return Expr(formalSequenceTraversal(.map, stateExpr, parameter: parameter, body: transform(element).stateExpr))
  }

  /// Keeps matching elements in sequence order, including duplicates.
  @_disfavoredOverload
  public func filter<Predicate: TypedExpression<Bool>>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<ExpressionValue> {
    selecting(file: file, line: line, column: column, where: predicate)
  }

  /// Counts matching positions, including repeated values.
  public func count<Predicate: TypedExpression<Bool>>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    where predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<Int> {
    selecting(file: file, line: line, column: column, where: predicate).count
  }

  /// Selects formal sequence members that satisfy `predicate`.
  public func selecting<Predicate: TypedExpression<Bool>>(
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    where predicate: (WithValue<ExpressionValue.Element>) -> Predicate
  ) -> Expr<ExpressionValue> {
    let binding = generatedBinderName(file: file, line: line, column: column)
    let element = WithValue<ExpressionValue.Element>(expression: .variable(binding))
    return Expr(.sequenceSelect(stateExpr, binding, predicate(element).stateExpr))
  }
}

public enum SequenceFoldDirection: Hashable, Sendable {
  case left, right
}

extension StateExpr {
  // The IR always binds (element, accumulator), irrespective of the Swift argument order.
  package static func sequenceFold(
    _ direction: SequenceFoldDirection, _ base: StateExpr, initial: StateExpr,
    first: String, second: String, body: StateExpr
  ) -> StateExpr {
    let parameters = direction == .left ? [second, first] : [first, second]
    return .foldFunction(FormalLambda(parameters: parameters, body: body),
                         initial: initial, sequence: base, direction: direction)
  }
}

extension TypedExpression where ExpressionValue: FormalSequenceValue {
  /// Combines the accumulator with each element from first to last, like Swift's Sequence.reduce.
  @_disfavoredOverload
  public func reduce<Result: TLAValueType, Combined: TypedExpression<Result>>(
    _ initial: some TypedExpression<Result>,
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ combine: (Expr<Result>, Expr<ExpressionValue.Element>) -> Combined
  ) -> Expr<Result> {
    let first = generatedBinderName(file: file, line: line, column: column &* 2)
    let second = generatedBinderName(file: file, line: line, column: (column &* 2) &+ 1)
    let body = combine(Expr(.variable(first)), Expr(.variable(second)))
    return Expr(.sequenceFold(.left, stateExpr, initial: initial.stateExpr,
                              first: first, second: second, body: body.stateExpr))
  }

  /// Combines each element with the accumulator, starting at the last element.
  public func foldRight<Result: TLAValueType, Combined: TypedExpression<Result>>(
    _ initial: some TypedExpression<Result>,
    file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
    _ combine: (Expr<ExpressionValue.Element>, Expr<Result>) -> Combined
  ) -> Expr<Result> {
    let first = generatedBinderName(file: file, line: line, column: column &* 2)
    let second = generatedBinderName(file: file, line: line, column: (column &* 2) &+ 1)
    let body = combine(Expr(.variable(first)), Expr(.variable(second)))
    return Expr(.sequenceFold(.right, stateExpr, initial: initial.stateExpr,
                              first: first, second: second, body: body.stateExpr))
  }
}

/// Folds a sequence from its last position to its first.
///
/// Each step calls `combine` with the element and the result so far. An empty
/// sequence returns the initial value.
public func Fold<Sequence: FormalSequenceValue, Result: TLAValueType, Combined: TypedExpression<Result>>(
  _ sequence: some TypedExpression<Sequence>,
  startingWith initial: some TypedExpression<Result>,
  file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
  _ combine: (Expr<Sequence.Element>, Expr<Result>) -> Combined
) -> Expr<Result> {
  sequence.foldRight(initial, file: file, line: line, column: column, combine)
}

/// Starts a formal fold from a concrete formal value.
public func Fold<Sequence: FormalSequenceValue, Result: TLAValueType, Combined: TypedExpression<Result>>(
  _ sequence: some TypedExpression<Sequence>,
  startingWith initial: Result,
  file: StaticString = #fileID, line: UInt = #line, column: UInt = #column,
  _ combine: (Expr<Sequence.Element>, Expr<Result>) -> Combined
) -> Expr<Result> {
  Fold(sequence, startingWith: initial.expr, file: file, line: line, column: column, combine)
}

extension TypedExpression where ExpressionValue: FormalZeroBasedSequenceValue {
  /// The formal number of elements in a zero-based sequence.
  @_disfavoredOverload
  public var count: Expr<Int> {
    Expr<Int>(.cardinality(.domain(stateExpr)))
  }
}

extension TypedExpression where ExpressionValue: FormalSequenceValue {
  /// Reads a formal sequence at a one-based formal index.
  public func at(_ index: some TypedExpression<Int>) -> Expr<ExpressionValue.Element> {
    Expr(.tupleDynamicAccess(stateExpr, index.stateExpr))
  }
}

extension TypedExpression {
  /// Reads a zero-based formal sequence at a formal index.
  public subscript<Element: TLAValueType>(_ index: some TypedExpression<Int>) -> Expr<Element>
  where ExpressionValue == ZeroBasedSequence<Element> {
    Expr<Element>(.functionApply(stateExpr, index.stateExpr))
  }

  /// Replaces one value in a zero-based formal sequence.
  public func updating<Element: TLAValueType>(
    _ index: some TypedExpression<Int>,
    to value: some TypedExpression<Element>
  ) -> Expr<ZeroBasedSequence<Element>> where ExpressionValue == ZeroBasedSequence<Element> {
    Expr(.except(stateExpr, index.stateExpr, value.stateExpr))
  }

}

extension Var {
  package func inserting<Element: TLAValueType>(_ element: Element) -> ActionExpr
  where T == SetExpr<Element> {
    inserting(element.expr)
  }

  package func inserting<Element: TLAValueType>(_ element: some TypedExpression<Element>) -> ActionExpr
  where T == SetExpr<Element> {
    .assign(.named(name), .union(stateExpr, .setLiteral([element.stateExpr])))
  }

  package func removing<Element: TLAValueType>(_ element: Element) -> ActionExpr
  where T == SetExpr<Element> {
    .assign(.named(name), .setDifference(stateExpr, .setLiteral([element.stateExpr])))
  }

  package func removing<Element: TLAValueType>(_ element: some TypedExpression<Element>) -> ActionExpr
  where T == SetExpr<Element> {
    .assign(.named(name), .setDifference(stateExpr, .setLiteral([element.stateExpr])))
  }
}

package func finiteDomainIndex<Domain: FiniteTLAValueDomain>(_ index: Domain) -> StateExpr {
  if let issue = Domain.sourceIssue {
    return .sourceIssue(issue)
  }
  let value = index.tlaValue
  guard Domain.tlaValues.contains(value) else {
    return .sourceIssue(.finiteDomainValue(
      type: String(reflecting: Domain.self),
      value: value.description
    ))
  }
  return .value(value)
}
