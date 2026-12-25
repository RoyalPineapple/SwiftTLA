import SwiftSyntax

extension Gate {
    /// Both the model macro and the build plugin see the declaration as Swift tokens.
    /// Ignore formatting and comments. Keep token boundaries and the enclosing Swift names.
    package struct Record: Sendable {
        package let name: String
        package let digest: String
        package let key: String

        package init(_ model: StructDeclSyntax, file: String, enclosing: [String]) {
            self.init(name: (enclosing + [model.name.text]).joined(separator: "."), file: file, syntax: [Syntax(model)])
        }

        /// `typealias BellDriver = Driver<FadingBell>`: the generic model read with the alias's arguments, under its name.
        package init(_ alias: TypeAliasDeclSyntax, of model: StructDeclSyntax, file: String) {
            self.init(name: alias.name.text, file: file, syntax: [Syntax(alias), Syntax(model)])
        }

        private init(name: String, file: String, syntax: [Syntax]) {
            self.name = name
            let filename = file.split(separator: "/").last ?? ""
            // A stable FNV-1a checksum for stale build products. Swift.Hasher changes between processes.
            var checksum: UInt64 = 0xcbf2_9ce4_8422_2325
            for token in syntax.flatMap({ $0.tokens(viewMode: .sourceAccurate) }) {
                for byte in token.text.utf8 {
                    checksum = (checksum ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
                }
                checksum &*= 0x0000_0100_0000_01b3
            }
            digest = String(checksum, radix: 16)
            key = "\(filename):\(name):\(digest)"
        }
    }
}
