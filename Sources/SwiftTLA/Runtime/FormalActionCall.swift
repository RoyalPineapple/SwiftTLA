package func formalActionCall(named name: String, arguments: [TLAValue]) -> String {
  arguments.isEmpty ? name : "\(name)(\(arguments.map(\.description).joined(separator: ", ")))"
}

/// One formal action with concrete argument values at a source or tool boundary.
public struct FormalActionCall: Codable, Sendable, Hashable, CustomStringConvertible {
  public let name: String
  public let arguments: [TLAValue]
  public init(name: String, arguments: [TLAValue] = []) {
    self.name = name
    self.arguments = arguments
  }
  public var description: String {
    formalActionCall(named: name, arguments: arguments)
  }
}
