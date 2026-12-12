/// The one writer of a module's frame: the `MODULE` line, header comments, `EXTENDS`, the body and the terminator.
///
/// Definitions known only after rendering (configured constant values, linked generated refinements and
/// temporal obligations) are appended through `appending(_:)`. Nothing edits the text after the frame writes it.
package struct TLAModuleSource: Sendable, Hashable {
    package let name: String
    private var headerComments: [String]
    /// The `EXTENDS` line, the body and any appended definitions: one element for each line or definition.
    private var content: [String]

    package init(name: String, headerComments: [String] = [], extends: [String], body: [String]) {
        self.name = name
        self.headerComments = headerComments
        content = (extends.isEmpty ? [] : ["EXTENDS \(extends.joined(separator: ", "))"]) + body
    }

    /// The module with these definitions after its body, before the terminator.
    package func appending(_ definitions: [String]) -> Self {
        var result = self
        result.content += definitions
        return result
    }

    /// The module extending `module` as well, or nil when the frame cannot add it (its content is one block
    /// of text, as a checking view's is).
    package func extending(_ module: String) -> Self? {
        var result = self
        guard let first = content.first, first.hasPrefix("EXTENDS ") else {
            result.content.insert("EXTENDS \(module)", at: 0)
            return result
        }
        guard !first.contains("\n") else { return nil }
        guard !first.dropFirst("EXTENDS ".count).components(separatedBy: ", ").contains(module) else { return self }
        result.content[0] = first + ", " + module
        return result
    }

    /// Whether the frame's `EXTENDS` line names `module`.
    package func extends(_ module: String) -> Bool {
        guard let first = content.first, first.hasPrefix("EXTENDS "), !first.contains("\n") else { return false }
        return first.dropFirst("EXTENDS ".count).components(separatedBy: ", ").contains(module)
    }

    package var text: String {
        let header = [moduleLine] + headerComments
        let encodesStrings = (header + content).contains { $0.contains(FormalStringEncoding.prefix) }
        return (header + (encodesStrings ? [FormalStringEncoding.declaration] : []) + content + ["===="])
            .joined(separator: "\n") + "\n"
    }

    package var declaresConfiguredInt64: Bool { headerComments.contains(ConfiguredInt64.declaration) }

    /// The module with its configured Int64 operations read as mathematical integers.
    package func checkingView() throws -> Self {
        guard declaresConfiguredInt64 else { return self }
        guard headerComments == [ConfiguredInt64.declaration] else { throw ConfiguredInt64.invalidCheckingView() }
        let view = try ConfiguredInt64.checkingModuleView(([moduleLine] + headerComments + content).joined(separator: "\n"))
        guard view.hasPrefix(moduleLine + "\n") else { throw ConfiguredInt64.invalidCheckingView() }
        var result = self
        result.headerComments = []
        result.content = [String(view.dropFirst(moduleLine.count + 1))]
        return result
    }

    private var moduleLine: String { "---- MODULE \(name) ----" }
}
