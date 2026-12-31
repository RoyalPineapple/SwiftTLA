import Testing

struct LinkedLibraryGeneratedDigestTests {
    private static let call = """
        @TLAModel struct CallSlot {
            private(set) var answered = false

            @Action mutating func receive(operation: Bool, recipient: Bool) throws {
                try #when(ReplyAdmission.accepts(operation, recipient))
                answered = true
            }
        }
        """

    private static func digest(
        of model: String, rule: String, additional: [String] = []
    ) throws -> DependencyIdentity {
        let admission = """
            @TLALibrary public enum ReplyAdmission {
                public static func accepts(_ operation: Bool, _ recipient: Bool) -> Bool {
                    \(rule)
                }
            }
            """
        return try DependencyIdentity(model, libraries: [admission] + additional)
    }

    private static func unused(_ flag: Bool) -> String {
        "@TLALibrary public enum Unused { public static func flag() -> Bool { \(flag) } }"
    }

    @Test func changingAdmissionRulesChangesOnlyTheDependentDigest() throws {
        let original = try Self.digest(of: Self.call, rule: "operation && recipient")
        let changed = try Self.digest(of: Self.call, rule: "operation || recipient")
        let unused = try Self.digest(of: Self.call, rule: "operation && recipient", additional: [Self.unused(false)])
        #expect(original.checked != changed.checked)
        #expect(original.generated != changed.generated)
        #expect(original == unused)
    }

    @Test func changingALibraryReadOnlyByAnInvariantChangesTheDigest() throws {
        let source = """
            @TLAModel struct ClaimOnlyLibrary {
                private(set) var ready = false
                @Action mutating func prepare() { ready = true }
                @Invariant var consistent: Bool {
                    ReplyAdmission.accepts(true, ready) == ready
                }
            }
            """
        let original = try Self.digest(of: source, rule: "operation && recipient")
        let changed = try Self.digest(of: source, rule: "operation || recipient")
        let unused = try Self.digest(of: source, rule: "operation && recipient", additional: [Self.unused(false)])
        let changedUnused = try Self.digest(of: source, rule: "operation && recipient", additional: [Self.unused(true)])
        #expect(original.checked != changed.checked)
        #expect(original.generated != changed.generated)
        #expect(original == unused)
        #expect(unused == changedUnused)
    }

    @Test func changingTheTransitiveReplyRuleChangesTheDependentDigest() throws {
        func digest(_ body: String) throws -> DependencyIdentity {
            let rule = """
                @TLALibrary public enum ReplyRule {
                    public static func accepts(_ operation: Bool, _ recipient: Bool) -> Bool { \(body) }
                }
                """
            return try Self.digest(of: Self.call, rule: "ReplyRule.accepts(operation, recipient)", additional: [rule])
        }
        let original = try digest("operation && recipient")
        let changed = try digest("operation || recipient")
        #expect(original.checked != changed.checked)
        #expect(original.generated != changed.generated)
    }
}
