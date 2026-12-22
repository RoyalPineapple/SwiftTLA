/// The header comment that marks a module written with SwiftTLA's configured 64-bit integers.
package enum ConfiguredInt64Header {
  package static let declaration = "\\* SwiftTLA configured integers: int64-v1"

  package static func isDeclared(in source: String) -> Bool {
    source.split(separator: "\n").dropFirst().prefix(while: { $0.hasPrefix("\\*") })
      .contains(Substring(declaration))
  }
}
