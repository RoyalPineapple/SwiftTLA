import Foundation
import SwiftTLAGateCore
import Testing

@Suite struct AuthoringGateTests {
    @Test(arguments: ["@TLAModel enum Wrong {}", "@SwiftTLAMacros.TLAModel class Wrong {}", "@PortModel actor Wrong {}"])
    func aWrongHostCannotReceiveASuccessRecord(_ source: String) {
        let result = Gate.check(source: source, file: "Wrong.swift")
        #expect(result.diagnostics.map(\.message) == ["@TLAModel requires a struct."])
    }

    @Test(arguments: ["enum Outer { case value; @TLAModel struct Hidden {} }", "#if DEBUG\n@TLAModel struct Hidden {}\n#endif"])
    func aModelCannotBeSilentlySkipped(_ source: String) {
        let result = Gate.check(source: source, file: "Hidden.swift")
        #expect(result.diagnostics.first?.message.contains("file scope") == true)
    }

    @Test func aNamespaceQualifiesItsModelsWithoutGrantingTheSetterAccessOfAnOuterModel() {
        let source = """
            enum Outer {
                enum Nested {
                    @TLAModel struct Counter {
                        private(set) var value = 0
                        @Action mutating func reset() { value = 0 }
                    }
                }
            }
            """
        let accepted = Gate.check(source: source, file: "Counter.swift")
        #expect(accepted.diagnostics.isEmpty)
        #expect(accepted.declarations.map(\.record.name) == ["Outer.Nested.Counter"])
        let exposed = Gate.check(source: source.replacingOccurrences(of: "private(set) ", with: ""), file: "Counter.swift")
        #expect(exposed.diagnostics.first?.message.contains("`private(set) var value") == true)
        let imported = Gate.check(source: "import Foundation\n" + source, file: "Counter.swift")
        #expect(imported.diagnostics.first?.message.contains("imports only SwiftTLA") == true)
    }

    @Test(arguments: [
        ("mutating func reset() { count = 0 }", "mutating method", "reset"),
        ("var exposed = 0", "can be set", "exposed"),
        ("class Box {}", "a class inside a model", "Box"),
        ("@Process static func run() async throws { try await tick() }\n    @Step private mutating func tick() {}",
            "process function", "run"),
        ("@Action mutating func first() { second() }\n    @Action mutating func second() {}",
            "calls the @Action", "second()"),
        ("private func work() { withUnsafeBytes(of: count) { _ in } }", "outside Swift's memory", "withUnsafeBytes"),
        ("@Action mutating func now() { _ = Date() }", "hidden input", "Date"),
        ("@Action mutating func mix() { _ = [1, 2].shuffled() }", "hidden input", "shuffled"),
        ("private(set) var members: Set<Int> = []; @Action mutating func take() { for n in members { count += n } }",
            "hash order", "members")
    ] as [(String, String, String)])
    func refusesAtAuthoredSyntax(member: String, message: String, place: String) throws {
        let source = """
            @TLAModel struct Example {
                private(set) var count = 0
                \(member)
            }
            """
        let result = Gate.check(source: source, file: "Example.swift")
        #expect(result.models.isEmpty)
        let issue = try #require(result.diagnostics.first)
        #expect(issue.message.contains(message), "\(issue)")
        #expect(issue.span.file == "Example.swift")
        #expect(issue.line == 3)
        #expect(String(decoding: Array(source.utf8)[issue.span.utf8], as: UTF8.self) == place)
    }

    @Test func aRefusalKeepsAllDiagnosticsAndIndependentModels() {
        let source = """
            @TLAModel struct Broken {
                var exposed = 0
                mutating func reset() { exposed = 0 }
            }
            @TLAModel struct Counter {
                private(set) var count = 0
                @Action mutating func tick() { count += 1 }
            }
            """
        let result = Gate.check(source: source, file: "Counters.swift")
        #expect(result.models.map(\.name.swift) == ["Counter"])
        #expect(result.diagnostics.map(\.line) == [2, 3])
    }
}
