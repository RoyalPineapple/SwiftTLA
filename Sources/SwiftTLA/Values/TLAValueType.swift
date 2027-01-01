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
  public static var formalValueShape: FormalValueShape { .unsupported(String(reflecting: Self.self)) }

  package func preservesFormalValue(_ original: TLAValue) -> Bool {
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
extension String: TLAValueType {
  @inlinable public static var _formalKind: _FormalKind { .string }
  public static var formalValueShape: FormalValueShape { .string }
  public static var defaultValue: String { "" }
  /// A formal string enters Swift in Unicode NFC, so Swift equality on it is formal equality.
  public init?(formalValue: TLAValue) {
    guard case .string(let value) = formalValue else { return nil }
    self = value.precomposedStringWithCanonicalMapping
  }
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
/// A model with no inputs of a kind (a linked top model that takes no messages) has `Never` for them.
extension Never: TLAValueConvertible { public var tlaValue: TLAValue { switch self {} } }
