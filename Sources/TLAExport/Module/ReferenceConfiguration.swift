import TLAPlusParser
import TLAPlusSyntax

extension ExportedConfiguration {
    /// The reference tool already chose the behavior and supplied the constants.
    /// Preserve its bytes, including CRLFs, comments and blank lines.
    package static func reference(
        declarations: String, checkDeadlock: Bool, invariants: [String], properties: [String], postcondition: String? = nil
    ) throws(ExportDefect) -> String {
        var result = "CHECK_DEADLOCK \(checkDeadlock ? "TRUE" : "FALSE")\n"
        result += declarations
        if result.utf8.last != 10 { result += "\n" }
        func append(_ keyword: String, _ name: String) throws(ExportDefect) {
            guard let identifier = TLAName(name) else { throw ExportDefect("Invalid reference check name \(name).") }
            let line = "\(keyword) \(identifier.text)"
            let parsed = Parser.parseConfigFile(source: line)
            guard !parsed.hasError, parsed.directives.count == 1, parsed.description == line else {
                throw ExportDefect("Expected a single TLC directive for \(name).")
            }
            result += line + "\n"
        }
        for name in invariants { try append("INVARIANT", name) }
        for name in properties { try append("PROPERTY", name) }
        if let postcondition { try append("POSTCONDITION", postcondition) }
        return result
    }
}
