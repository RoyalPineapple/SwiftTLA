import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A `@Process` and its `@Step` methods become a position field and one action for each step.
@Suite struct ProcessGateTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    @Test(arguments: ["Countdown", "Mutex", "Relay", "Handshake", "Selection"])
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

    @Test func aKeptValueIsReadOnlyWhereTheProcessHasIt() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Relay.swift"), encoding: .utf8)
        let model = try #require(Gate.check(source: source, file: "Relay.swift").models.first)
        let exported = try model.exported()
        // The kept value starts as `nil`; reading it is defined because only the step after the
        // one that sets it reads it.
        #expect(exported.tla.contains("/\\ message = None"))
        #expect(exported.tla.contains("deliver_defined == position = \"deliver\" => message /= None"))
    }

    @Test func aModelWithoutAProcessStillDoesNotCheckForDeadlock() throws {
        let source = "@TLAModel struct M {\n    var a = 0\n    @Action mutating func f() throws { try #when(a == 0); a = 1 }\n}\n"
        let model = try #require(Gate.check(source: source, file: "M.swift").models.first)
        #expect(try model.exported().configuration.contains("CHECK_DEADLOCK FALSE"))
    }

    /// Each refusal names the authored place.
    @Test(arguments: [
        ("@Fair @Process static func run() async throws { try await a() }\n@Step private mutating func a() { x = 1 }",
            "A process is fair already; `@Fair(.strong)` asks for strong fairness.", "@Fair"),
        ("@Process static func run() async throws { try await a(); try await a() }\n@Step private mutating func a() { x = 1 }",
            "`a` is awaited in one place in the process.", "a()"),
        ("@Process static func run() async throws { try await b() }\n@Step private mutating func a() { x = 1 }",
            "`b` is not a `@Step` of this model; a process awaits only its steps.", "b"),
        ("@Process static func run() async throws { let v = try await a(); try await b(v) }\n"
            + "@Step private mutating func a() { x = 1 }\n@Step private mutating func b(_ v: Int) { x = v }",
            "The process keeps what `a` returns, so it returns a value that is not optional.", "a()"),
        ("@Process static func run() async throws { while let v = try await a() { try await b(v) } }\n"
            + "@Step private mutating func a() -> Int { 1 }\n@Step private mutating func b(_ v: Int) { x = v }",
            "The process binds `a` in a condition, so it returns an optional.", "a()"),
        ("@Process static func run() async throws { let x = try await a(); try await b(x) }\n"
            + "@Step private mutating func a() -> Int { 1 }\n@Step private mutating func b(_ v: Int) { x = v }",
            "`x` is a property already; give the kept value another name.", "x"),
        ("@Process static func run() async throws { while true { } }\n@Step private mutating func a() { x = 1 }",
            "A loop in a process awaits a `@Step`; otherwise it never gives way.", "while"),
        ("@Process static func run() async throws { try await a() }\n@Step mutating func a() { x = 1 }",
            "A step is `private`: only its process runs it.", "a"),
        ("@Process static func run() async throws { try await a() }\n@Step private mutating func a() -> Bool { true }",
            "`a` returns a value: keep it with `let`, or test a Bool with `if`, `while` or `guard`.", "a()"),
        ("@Process static func run() async throws { while try await a() { } }\n@Step private mutating func a() { x = 1 }",
            "The process tests what `a` returns, so it returns `Bool` or `Progress<Bool>`.", "a()"),
        ("@Step private mutating func a() { x = 1 }",
            "A `@Step` is awaited by the model's `@Process`; this model has none.", "a"),
        ("var position = 0\n@Process static func run() async throws { try await a() }\n@Step private mutating func a() { x = 1 }",
            "`position` is where the process waits; name the property something else.", "run"),
        ("@Process static func run() async throws { try await a() }\n@Step private mutating func a() { x = 1 }\n"
            + "@Step private mutating func b() { x = 2 }",
            "The process never awaits `b`, so it never runs.", "b"),
        ("@Process static func run() async throws { try await p(); try await p() }\n"
            + "private func p() async throws { try await a() }\n@Step private mutating func a() { x = 1 }",
            "`p` is awaited in one place in the process.", "p()"),
        ("@Process static func run() async throws { let v = try await p(); try await b(v) }\n"
            + "private func p() async throws { try await a() }\n@Step private mutating func a() { x = 1 }\n"
            + "@Step private mutating func b(_ v: Int) { x = v }",
            "The procedure `p` returns nothing. Await it on its own line.", "p()"),
        ("@Process static func run() async throws { try await a() }\n@Step private mutating func a() { x = 1 }\n"
            + "static func p() async throws { try await a() }",
            "A procedure is a `private func name() async throws` with an optional return type.", "p"),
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
