import SwiftSyntax

extension Gate {
    /// Both the model macro and the build plugin see the declaration as Swift tokens.
    /// Ignore formatting and comments. Keep token boundaries and the enclosing Swift names.
    package struct Record: Sendable {
        package let name: String
        package let digest: String
        package let key: String

        package init(_ model: StructDeclSyntax, file: String, enclosing: [String]) {
            name = (enclosing + [model.name.text]).joined(separator: ".")
            let filename = file.split(separator: "/").last ?? ""
            // A stable FNV-1a checksum for stale build products. Swift.Hasher changes between processes.
            var checksum: UInt64 = 0xcbf2_9ce4_8422_2325
            for token in model.tokens(viewMode: .sourceAccurate) {
                for byte in token.text.utf8 {
                    checksum = (checksum ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
                }
                checksum &*= 0x0000_0100_0000_01b3
            }
            digest = String(checksum, radix: 16)
            key = "\(filename):\(name):\(digest)"
        }
    }

    /// The opening lines of the record file the build plugin compiles into a gated target. The plugin cannot see a
    /// target's settings, but this file is compiled with them. Without MemberImportVisibility, a member that any module
    /// imported by any file of the target adds to a standard type (`extension Array { var isEmpty }`) is visible in every
    /// file, also in a model's file that imports only SwiftTLA, and the gate, which reads only the target, would read the
    /// standard word where Swift calls that member.
    package static func recordGuard(module: String) -> String {
        """
        #if !hasFeature(MemberImportVisibility)
        #error("SwiftTLAGate: add .enableUpcomingFeature(\\"MemberImportVisibility\\") to the swiftSettings of the target of \
        module \(module) (Swift 6.1 or later). Without it, a member another module adds to a standard type, such as \
        `extension Array { var isEmpty }`, replaces the standard one in every file of the target, also in a model's file that \
        does not import that module, and the gate reads the standard meaning.")
        #endif
        """
    }
}
