import Testing

/// `swifttla-export --set name=value` gives a setting its value for the exported configuration. The name is
/// command-line text, so the export checks it against the settings the models declare.
struct ExportSettingValueTests {
    private static let source = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        public struct Limited {
            public let limit: Int
            private(set) var count = 0

            @Action public mutating func increment() throws {
                try #when(count < limit)
                count += 1
            }
        }
        """

    @Test("A value for a declared setting is accepted")
    func declaredSettingIsAccepted() throws {
        let result = try runGateOnly(files: [("Limited.swift", Self.source)], arguments: ["--set", "limit=2"])
        #expect(result.status == 0, "\(result.output)")
    }

    @Test("A setting whose Swift name needs backticks is named without them")
    func backtickedSettingIsNamedPlainly() throws {
        let source = Self.source.replacingOccurrences(of: "limit", with: "`default`")
        for name in ["default", "`default`"] {
            let result = try runGateOnly(files: [("Limited.swift", source)], arguments: ["--set", "\(name)=2"])
            #expect(result.status == 0, "\(name): \(result.output)")
        }
    }

    @Test("A misspelled setting name is refused instead of exporting the default")
    func misspelledSettingIsRefused() throws {
        let result = try runGateOnly(files: [("Limited.swift", Self.source)], arguments: ["--set", "limt=2"])
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("--set limt: no model declares a setting `let limt`"), "\(result.output)")
    }
}
