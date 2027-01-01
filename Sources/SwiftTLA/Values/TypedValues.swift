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

extension Optional: TLAValueType, TLAValueConvertible where Wrapped: TLAValueType {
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
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.sourceIssue == rhs.sourceIssue && lhs.tlaValue == rhs.tlaValue
  }
  public func hash(into hasher: inout Hasher) {
    hasher.combine(sourceIssue)
    hasher.combine(tlaValue)
  }

  public subscript(_ key: Domain) -> Range? { values[key] }
}
// swiftlint:enable identifier_name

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
}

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
}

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
}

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
}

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
