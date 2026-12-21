/// Keep expressions and escaped strings in the TLA+ module. A configuration
/// binds them by operator name instead of asking the CFG parser to read them.
package enum TLCConfigurationLiteral {
    package static func accepts(_ value: Int) -> Bool {
        (0...1_000_000_000).contains(value)
    }

    package static func accepts(_ value: String) -> Bool {
        !value.unicodeScalars.contains { $0 == "\"" || $0 == "\\" || $0.value < 32 }
    }
}
