import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct OutputHandlerHeaderTests {
    private static let linked = #"@Outputs(of: \Self.$chime)"#
    private static let owned = #"@Outputs(of: \Self.bell)"#
    private static let signature = "private mutating func chimeSaid(_ output: LinkedChime.Output)"
    private static let signatureDiagnostic = #"Write a handler as @Outputs(of: \.member) mutating func name(_ output: Member.Output): one parameter, the member's output, no result, not async."#

    private static func check(replacing replacements: [(String, String)]) throws -> Gate.Result {
        let file = LinkedMemberExportTests.file
        var source = try String(contentsOf: file, encoding: .utf8)
        // Change just the first (LinkedDoorbell) handler. The roomy and owned variants remain real controls.
        for (original, replacement) in replacements {
            let range = try #require(source.range(of: original))
            source.replaceSubrange(range, with: replacement)
        }
        return Gate.check(source: source, file: file.path)
    }

    private static func refuse(_ result: Gate.Result, message: String) {
        #expect(!result.models.contains { $0.name.swift == "LinkedDoorbell" })
        #expect(result.models.contains { $0.name.swift == "OwnedDoorbell" })
        #expect(result.models.contains { $0.name.swift == "RoomyLinkedDoorbell" })
        #expect(result.diagnostics.contains { $0.message == message }, "\(result.diagnostics)")
    }

    @Test(arguments: ["Self", "LinkedDoorbell"])
    func handlerRootNamesItsActualOwner(root: String) throws {
        let result = try Self.check(replacing: [
            (Self.owned, "@Outputs(of: \\\(root).bell)"),
            (Self.linked, "@Outputs(of: \\\(root).$chime)")
        ])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "LinkedDoorbell" })
        let exported = try model.exported()
        let original = try LinkedMemberExportTests.model("LinkedDoorbell").exported()
        #expect(exported.tla == original.tla)
    }

    @Test(arguments: [
        (#"@Outputs(of: \Unrelated.$chime)"#,
         #"Name a member marked @Owned or @Linked with a key path to it: @Outputs(of: \Self.bell) for an owned member, @Outputs(of: \Self.$chime) for a linked one."#),
        (#"@Outputs(of: \Self.chime)"#,
         #"'chime' is @Linked: name it by its door, @Outputs(of: \Self.$chime)."#)
    ])
    func rejectsWrongLinkedPath(mark: String, message: String) throws {
        let result = try Self.check(replacing: [(Self.linked, mark)])
        Self.refuse(result, message: message)
    }

    @Test func rejectsAnOwnedPropertyNamedAsADoor() throws {
        let result = try Self.check(replacing: [(Self.owned, #"@Outputs(of: \Self.$bell)"#)])
        Self.refuse(result, message: #"'bell' is @Owned: name it by its property, @Outputs(of: \Self.bell)."#)
    }

    @Test func rejectsTwoHandlersForOneMember() throws {
        let extra = #"""
            @Outputs(of: \Self.$chime)
            private mutating func chimeAlsoSaid(_ output: LinkedChime.Output) {
                switch output { case .chimed(let count): confirmed = count }
            }

            @Invariant var confirmationsMatch
            """#
        let result = try Self.check(replacing: [("@Invariant var confirmationsMatch", extra)])
        Self.refuse(result, message: "'chime' already has an @Outputs method. One method takes every output of a member: switch over it.")
    }

    @Test(arguments: [
        "@Owned private(set) var lights: [Light] = []",
        "@Owned private(set) var lights: [Int: Light] = [:]",
    ], [false, true])
    func rejectsInvalidCopyDeclarationBeforeHandlerArity(member: String, handlerFirst: Bool) throws {
        let handler = """
            @Outputs(of: \\Self.lights)
            private mutating func lightSaid(_ output: Light.Output, from id: MemberID<Light>) {
                switch output { case .switched: lit += 1 }
            }
            """
        let declarations = handlerFirst ? [handler, member] : [member, handler]
        let source = """
            @TLAModel struct Light {
                @Outputs enum Output { case switched }

                private(set) var on = false
                @Action mutating func toggle() {
                    on = !on
                    outputs.switched()
                }
            }

            @TLAModel struct CopyHandlerOwner {
                private(set) var lit = 0
                \(declarations.joined(separator: "\n"))
            }
            """
        let result = Gate.check(source: source, file: "CopyHandlerOwner.swift")
        #expect(result.models.contains { $0.name.swift == "Light" })
        #expect(!result.models.contains { $0.name.swift == "CopyHandlerOwner" })
        let first = try #require(result.diagnostics.first)
        #expect(first.message.contains("[MemberID<Device>: Device] = [:]"), "\(result.diagnostics)")
        let memberRange = try #require(source.range(of: member))
        let memberSpan = source[..<memberRange.lowerBound].utf8.count..<source[..<memberRange.upperBound].utf8.count
        #expect(first.span.utf8.lowerBound >= memberSpan.lowerBound)
        #expect(first.span.utf8.upperBound <= memberSpan.upperBound)

        let valid = source.replacingOccurrences(of: member,
            with: "@Owned private(set) var lights: [MemberID<Light>: Light] = [:]")
        let control = Gate.check(source: valid, file: "CopyHandlerOwner.swift")
        #expect(control.diagnostics.isEmpty, "\(control.diagnostics)")
        #expect(control.models.contains { $0.name.swift == "CopyHandlerOwner" })
    }

    @Test func rejectsAsyncHandlers() throws {
        let result = try Self.check(replacing: [(Self.signature, Self.signature + " async")])
        Self.refuse(result, message: Self.signatureDiagnostic)
    }

    @Test func rejectsHandlersWithAReturnValue() throws {
        let result = try Self.check(replacing: [
            (Self.signature, Self.signature + " -> Bool"),
            ("outputs.chimed(count: count)\n        }", "outputs.chimed(count: count)\n            return true\n        }")
        ])
        Self.refuse(result, message: Self.signatureDiagnostic)
    }
}
