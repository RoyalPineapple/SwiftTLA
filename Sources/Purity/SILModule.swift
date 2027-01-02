import Foundation

/// A module's SIL as the purity scan reads it: functions with their bodies, witness tables, globals and the types the
/// module declares.
///
/// Textual SIL is not a stable format. The reader keeps only what it recognizes, and the scan refuses every instruction
/// it does not know, so a new Swift version can add refusals but never let something through.
struct SILModule {
    struct Function {
        var head: String
        var body: [Substring] = []
        /// Whether the module defines it here, with a body, rather than declaring it. A body another module serialized
        /// for inlining (`public_external`, `shared_external`) is that module's: it is judged by its signature.
        var isDefined: Bool { !head.contains("_external ") && body.contains { $0.hasPrefix("bb") } }
    }

    struct Conformance: Hashable {
        let type: String
        let proto: String
    }

    var functions: [String: Function] = [:]
    /// Each conformance's requirements, by name, and the function that implements each.
    var tables: [Conformance: [String: String]] = [:]
    /// Each global by its symbol: whether it is a constant (`let`).
    var globals: [String: Bool] = [:]
    /// The stored field types of each struct, and the payload types of each enum, by declared name.
    var declarations: [String: [String]] = [:]
    /// Declarations that name a C function: `@_silgen_name` and `@_cdecl`.
    var cNames: [String] = []

    init(_ text: String) {
        var function: String?
        var table: Conformance?
        var nesting: [(name: String, indent: Int)] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let name = function {
                if line.hasPrefix("} // end sil function") { function = nil } else { functions[name]?.body.append(line) }
                continue
            }
            if let current = table {
                if line.hasPrefix("}") { table = nil; continue }
                if let match = line.firstMatch(of: Self.tableEntry) {
                    let requirement = String(match.1).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    tables[current, default: [:]][requirement] = String(match.2)
                }
                continue
            }
            if let open = nesting.last {
                let indent = line.prefix { $0 == " " }.count
                if line.trimmingCharacters(in: .whitespaces) == "}" && indent <= open.indent { nesting.removeLast(); continue }
                if let match = line.wholeMatch(of: Self.storedField) { declarations[open.name, default: []].append(String(match.1)) }
                if let match = line.wholeMatch(of: Self.payload) { declarations[open.name, default: []].append(String(match.1)) }
                // A type declared inside another: its own fields are its own.
                if Self.declarationWords.contains(where: line.contains), let match = line.firstMatch(of: Self.declarationHead) {
                    let name = String(match.1)
                    if declarations[name] == nil { declarations[name] = [] }
                    if line.trimmingCharacters(in: .whitespaces).hasSuffix("{") { nesting.append((name, indent)) }
                }
                continue
            }
            if line.hasPrefix("sil_scope") { continue }
            if line.hasPrefix("sil "), let match = line.firstMatch(of: Self.functionHead) {
                let name = String(match.1)
                functions[name] = Function(head: String(line))
                if line.trimmingCharacters(in: .whitespaces).hasSuffix("{") { function = name }
                continue
            }
            if line.hasPrefix("sil_witness_table"), let match = line.firstMatch(of: Self.tableHead) {
                let conformance = Conformance(type: match.1.trimmingCharacters(in: .whitespaces), proto: String(match.2))
                tables[conformance] = tables[conformance] ?? [:]
                table = conformance
                continue
            }
            if line.hasPrefix("sil_global"), let match = line.firstMatch(of: Self.global) {
                globals[String(match.1)] = line.contains("[let]")
                continue
            }
            if line.hasPrefix("@_silgen_name") || line.hasPrefix("@_cdecl") { cNames.append(String(line)) }
            if Self.declarationWords.contains(where: line.contains), let match = line.firstMatch(of: Self.declarationHead) {
                let name = String(match.1)
                if declarations[name] == nil { declarations[name] = [] }
                if line.trimmingCharacters(in: .whitespaces).hasSuffix("{") {
                    nesting.append((name, line.prefix { $0 == " " }.count))
                }
            }
        }
    }

    private static let declarationWords = ["struct ", "enum ", "class ", "actor ", "protocol "]
    nonisolated(unsafe) private static let functionHead = /^sil (?:\[[^\]]*\] |\w+ )*@(\S+) :/
    nonisolated(unsafe) private static let tableHead = /^sil_witness_table (?:\w+ )*(?:<[^{]*?> )?([^:]+): (\w+) module \w+ \{/
    nonisolated(unsafe) private static let tableEntry = /method #\w+\.("?[^:"!]+"?)(?:!\w+)?:.*: @(\S+)/
    nonisolated(unsafe) private static let global = /^sil_global (?:\[[^\]]*\] |\w+ )*@(\S+)/
    nonisolated(unsafe) private static let declarationHead =
        /^\s*(?:@\w+(?:\([^)]*\))? )*(?:(?:public|internal|private|fileprivate|package|final|indirect) )*(?:struct|enum|class|actor|protocol) (\w+)\b/
    nonisolated(unsafe) private static let storedField =
        /\s+@_hasStorage (?:@\w+ )*(?:(?:public|internal|private|fileprivate|package) )?(?:private\(set\) )?(?:var|let) \w+: (.+?) \{.*/
    nonisolated(unsafe) private static let payload = /\s+(?:indirect )?case \w+\((.*)\)\s*/
}
