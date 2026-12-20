import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A `@Process` and its `@Step` methods become a position field and one action for each step.
@Suite struct ProcessGateTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    @Test(arguments: ["Countdown", "Mutex"])
    func aProcessBecomesTheCommittedModule(file: String) throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/\(file).swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "\(file).swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(!result.models.isEmpty)
        for model in result.models {
            let committed = Self.folder.appendingPathComponent("Exported/\(model.name.swift).tla")
            #expect(try model.exported().tla == String(contentsOf: committed, encoding: .utf8))
        }
    }

    @Test func aFamilyKeepsAPositionForEachMember() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Mutex.swift"), encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: "Mutex.swift").models.first)
        #expect(model.dump.contains("process worker(id: int) at position: rest, acquire, release"), "\(model.dump)")
        let exported = try model.exported()
        // `@Unfair` leaves `rest` out of the family's promise; the other steps keep one each.
        #expect(exported.tla.contains("(\\A id \\in workers : WF_vars(acquire(id))) /\\ (\\A id \\in workers : WF_vars(release(id)))"))
        #expect(!exported.tla.contains("WF_vars(rest"))
        #expect(exported.configuration.contains("CHECK_DEADLOCK TRUE"))
    }

    @Test func aModelWithoutAProcessStillDoesNotCheckForDeadlock() throws {
        let source = "@TLAModel struct M {\n    var a = 0\n    @Action mutating func f() throws { try #when(a == 0); a = 1 }\n}\n"
        let model = try #require(Gate.check(source: source, file: "M.swift").models.first)
        #expect(try model.exported().configuration.contains("CHECK_DEADLOCK FALSE"))
    }

    /// Each refusal names the authored place.
    @Test(arguments: [
        ("@Process static func run() async throws { try await a() }\n@Unfair @Step private mutating func a() { x = 1 }",
            "`@Unfair` leaves a step out of a fair process's promise; this process makes none. Mark the process `@Fair`, or drop `@Unfair`.",
            "a"),
        ("@Process static func run() async throws { try await a(); try await a() }\n@Step private mutating func a() { x = 1 }",
            "`a` is awaited in one place in the process.", "a()"),
        ("@Process static func run() async throws { try await b() }\n@Step private mutating func a() { x = 1 }",
            "`b` is not a `@Step` of this model; a process awaits only its steps.", "b"),
        ("@Process static func run() async throws { let v = try await a(); try await b() }\n"
            + "@Step private mutating func a() -> Bool { true }\n@Step private mutating func b() { x = 1 }",
            "A value kept between steps is not in the gate yet.", "let v = try await a()"),
        ("@Process static func run() async throws { while true { } }\n@Step private mutating func a() { x = 1 }",
            "A loop in a process awaits a `@Step`; otherwise it never gives way.", "while"),
        ("@Process static func run() async throws { try await a() }\n@Step mutating func a() { x = 1 }",
            "A step is `private`: only its process runs it.", "a"),
        ("@Process static func run() async throws { try await a() }\n@Step private mutating func a() -> Bool { true }",
            "`a` returns a Bool: test it with `if`, `while` or `guard`.", "a()"),
        ("@Process static func run() async throws { while try await a() { } }\n@Step private mutating func a() { x = 1 }",
            "The process tests what `a` returns, so it returns `Bool` or `Progress<Bool>`.", "a()"),
        ("@Step private mutating func a() { x = 1 }",
            "A `@Step` is awaited by the model's `@Process`; this model has none.", "a"),
        ("var position = 0\n@Process static func run() async throws { try await a() }\n@Step private mutating func a() { x = 1 }",
            "`position` is where the process waits; name the property something else.", "run"),
    ] as [(String, String, String)])
    func aProcessOutsideTheSubsetIsRefused(members: String, message: String, place: String) throws {
        let source = "@TLAModel struct M {\n    var x = 0\n\(members)\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == message)
        let bytes = Array(source.utf8)[diagnostic.span.utf8]
        #expect(String(decoding: bytes, as: UTF8.self) == place)
    }
}
