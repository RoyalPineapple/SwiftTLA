import TLAPlusSyntax

/// The one writer of a module's frame: the `MODULE` line, header comments, `EXTENDS`, the body and the terminator.
///
/// Definitions known only after rendering (configured constant values, linked generated refinements and
/// temporal obligations) are appended through `appending(_:)`. Nothing edits the text after the frame writes it.
package struct TLAModuleSource: Sendable, Hashable {
    package let name: String
    private var headerComments: [String]
    private var imports: [String]
    private var content: [String]

    package init(name: String, headerComments: [String] = [], extends: [String], body: [String]) {
        self.name = name
        self.headerComments = headerComments
        imports = extends
        content = body
    }

    /// The module with these definitions after its body, before the terminator.
    package func appending(_ definitions: [String]) -> Self {
        var result = self
        result.content += definitions
        return result
    }

    package func extending(_ module: String) -> Self {
        guard !extends(module) else { return self }
        var result = self
        result.imports.append(module)
        return result
    }

    package func extends(_ module: String) -> Bool {
        imports.contains(module)
    }

    package var text: String {
        let header = [moduleLine] + headerComments
        let declarations = imports.isEmpty ? content : [extendsLine] + content
        let encodesStrings = (header + declarations).contains { $0.contains(FormalStringEncoding.prefix) }
        return (header + (encodesStrings ? [FormalStringEncoding.declaration] : []) + declarations + [Self.terminator])
            .joined(separator: "\n") + "\n"
    }

    package var declaresConfiguredInt64: Bool { headerComments.contains(ConfiguredInt64.declaration) }

    /// The module with its configured Int64 operations read as mathematical integers.
    package func checkingView() throws -> Self {
        guard declaresConfiguredInt64 else { return self }
        guard headerComments == [ConfiguredInt64.declaration] else { throw ConfiguredInt64.invalidCheckingView() }
        let header = moduleLine
        let view = try ConfiguredInt64.checkingModuleView(([header] + headerComments + content).joined(separator: "\n"))
        guard view.hasPrefix(header + "\n") else { throw ConfiguredInt64.invalidCheckingView() }
        var result = self
        result.headerComments = []
        result.content = [String(view.dropFirst(header.count + 1))]
        return result
    }

    private static let space = [UInt8(ascii: " ")]
    private static let terminator = TokenSyntax(.delimiter, text: "====").description

    // ModuleSyntax takes typed declarations. The body still contains rendered declarations and PlusCal comments.
    private var moduleLine: String {
        [
            TokenSyntax(.delimiter, text: "----"),
            TokenSyntax(.keyword, text: "MODULE", leadingTrivia: Self.space),
            TokenSyntax(.identifier, text: name, leadingTrivia: Self.space),
            TokenSyntax(.delimiter, text: "----", leadingTrivia: Self.space)
        ].map(\.description).joined()
    }

    private var extendsLine: String {
        var tokens = [TokenSyntax(.keyword, text: "EXTENDS")]
        for (index, name) in imports.enumerated() {
            if index > 0 { tokens.append(TokenSyntax(.punctuation, text: ",")) }
            tokens.append(TokenSyntax(.identifier, text: name, leadingTrivia: Self.space))
        }
        return tokens.map(\.description).joined()
    }
}
