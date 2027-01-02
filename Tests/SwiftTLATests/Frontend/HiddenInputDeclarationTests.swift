import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
import SwiftTLAModelExpansion
import SwiftTLAGateCore

@Suite("Hidden inputs in steps, their helpers and actions")
struct HiddenInputDeclarationTests {
    enum Placement: String, CaseIterable, Sendable { case step, helper, action }

    struct HiddenInput: Sendable, CustomTestStringConvertible {
        let name: String
        let body: String
        var testDescription: String { name }
    }

    static let inputs = [
        HiddenInput(name: "random", body: "flag = Int.random(in: 0...1)"),
        HiddenInput(name: "Date", body: "flag = Date().timeIntervalSince1970 > 0 ? 1 : 0"),
        HiddenInput(name: "UUID", body: "flag = UUID().hashValue"),
        HiddenInput(name: "global var", body: "flag = probeGlobal"),
        HiddenInput(name: "static var", body: "flag = ProbeShared.counter"),
        HiddenInput(name: "Set iteration", body: "for x in seen { if x > 0 { flag = x } }"),
        HiddenInput(name: "unsafe pointer", body: "withUnsafeMutablePointer(to: &flag) { $0.pointee = 1 }")
    ]

    private static func source(_ body: String, at placement: Placement) -> String {
        """
        @TLAModel struct Probe {
            private(set) var flag = 0
            private(set) var seen: Set<Int> = [1, 2]

            @Process private static func run() async throws {
                try await work()
            }

            @Step private mutating func work() {
                \(placement == .step ? body : placement == .helper ? "helper()" : "flag = 0")
            }

            private mutating func helper() {
                \(placement == .helper ? body : "flag = 1")
            }

            @Action mutating func act() {
                \(placement == .action ? body : "flag = 2")
            }
        }
        """
    }

    private static func messages(_ source: String) throws -> [String] {
        let file = Parser.parse(source: source)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let mark = try #require(model.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        _ = try MacroExpansionHost.ModelMacro.expansion(of: mark, providingMembersOf: model, conformingTo: [], in: context)
        return context.diagnostics.map(\.message)
    }

    @Test("A hidden input is refused wherever a turn or an action runs it", arguments: inputs, Placement.allCases)
    func refused(input: HiddenInput, placement: Placement) throws {
        // The macro refuses what it can judge from the model alone. A global, another type's static or a read in
        // a helper or action may name a sibling it cannot see, so it leaves those to the build plugin's module check.
        if ["random", "Date", "UUID", "unsafe pointer"].contains(input.name) {
            let found = try Self.messages(Self.source(input.body, at: placement))
            #expect(!found.isEmpty, "\(input.name) in the \(placement.rawValue) was accepted by the macro")
        }
        let sibling = "var probeGlobal = 0\nenum ProbeShared { static var counter = 0 }\n"
        let source = sibling + Self.source(input.body, at: placement)
        let read = try #require(source.range(of: input.body))
        let body = source[..<read.lowerBound].utf8.count..<source[..<read.upperBound].utf8.count
        let module = Gate.check(source: source, file: "Probe.swift")
        #expect(module.diagnostics.contains { $0.severity == .error && $0.span.utf8.overlaps(body) },
                "\(input.name) in the \(placement.rawValue): \(module.diagnostics.map(\.message))")
        #expect(module.models.isEmpty)
    }
}
