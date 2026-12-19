import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct PrimitiveTypeOwnershipTests {
    @Test("Model-local nominal Int, Bool and String are distinct from Swift's qualified primitives")
    func nominalNamesAndQualifiedPrimitives() throws {
        let source = #"""
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct NominalPrimitiveNames {
                enum Int: Swift.Int, CaseIterable, Sendable { case min = 7, max = 9 }
                enum Bool: Swift.String, CaseIterable, Sendable { case before, after }
                enum String: Swift.Int, CaseIterable, Sendable { case before = 17, after = 19 }

                private(set) var nominalNumber: Int = Int.min
                private(set) var nominalFlag: Bool = Bool.before
                private(set) var nominalText: String = String.before
                private(set) var number: Swift.Int = Swift.Int.min
                private(set) var flag: Swift.Bool = false
                private(set) var text: Swift.String = "begin"

                @Action mutating func advance() {
                    nominalNumber = Int.max
                    nominalFlag = Bool.after
                    nominalText = String.after
                    number += 1
                    flag = true
                    text = "end"
                }
            }
            """#
        let model = try CompiledModel(source: source, declarationNamed: "NominalPrimitiveNames")
        let fields: [(String, CompiledValueType)] = [
            ("nominalNumber", .named("Int")), ("nominalFlag", .named("Bool")), ("nominalText", .named("String")),
            ("number", .int), ("flag", .bool), ("text", .string)
        ]
        for (field, expected) in fields {
            #expect(try storedType(field, in: model) == expected)
        }
        let client = #"""
            @main struct Probe {
                static func main() throws {
                    var machine = try NominalPrimitiveNames.Machine.makeMachine()
                    show(machine.state)
                    try machine.step(.advance)
                    show(machine.state)
                }

                static func show(_ state: NominalPrimitiveNames.State) {
                    let number: NominalPrimitiveNames.Int = state.nominalNumber
                    let flag: NominalPrimitiveNames.Bool = state.nominalFlag
                    let text: NominalPrimitiveNames.String = state.nominalText
                    print(number.rawValue, flag.rawValue, text.rawValue, state.number, state.flag, state.text)
                }
            }
            """#
        let observed = try runExternalGeneratedConsumer(files: [("NominalPrimitiveNames.swift", source), ("Probe.swift", client)])
        try #require(observed.status == 0, "\(observed.output)")
        #expect(lines(observed.output) == ["7 before 17 \(Swift.Int.min) false begin", "9 after 19 \(Swift.Int.min + 1) true end"])
    }

    @Test("Model-local aliases resolve their targets even when named after other primitives")
    func unqualifiedAliases() throws {
        let source = #"""
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct PrimitiveAliases {
                typealias Int = Swift.Bool
                typealias Bool = Swift.String
                typealias String = Swift.Int

                private(set) var flag: Int = false
                private(set) var text: Bool = "begin"
                private(set) var number: String = 7

                @Action mutating func advance() {
                    flag = !flag
                    text = "end"
                    number += 1
                }
            }
            """#
        let model = try CompiledModel(source: source, declarationNamed: "PrimitiveAliases")
        #expect(try storedType("flag", in: model) == .bool)
        #expect(try storedType("text", in: model) == .string)
        #expect(try storedType("number", in: model) == .int)
        let client = #"""
            @main struct Probe {
                static func main() throws {
                    var machine = try PrimitiveAliases.Machine.makeMachine()
                    show(machine.state)
                    try machine.step(.advance)
                    show(machine.state)
                }

                static func show(_ state: PrimitiveAliases.State) {
                    let flag: Swift.Bool = state.flag
                    let text: Swift.String = state.text
                    let number: Swift.Int = state.number
                    print(flag, text, number)
                }
            }
            """#
        let observed = try runExternalGeneratedConsumer(files: [("PrimitiveAliases.swift", source), ("Probe.swift", client)])
        try #require(observed.status == 0, "\(observed.output)")
        #expect(lines(observed.output) == ["false begin 7", "true end 8"])
    }

    enum Spelling: String, CaseIterable, Sendable {
        case int = "Int"
        case bool = "Bool"
        case string = "String"

        fileprivate var target: (type: CompiledValueType, initial: String, successor: String, observed: [String]) {
            switch self {
            case .int: (.bool, "false", "true", ["false", "true"])
            case .bool: (.string, #""begin""#, #""end""#, ["begin", "end"])
            case .string: (.int, "7", "9", ["7", "9"])
            }
        }
    }

    @Test("A visible alias named Swift must retain the actual member type or receive an authored diagnostic",
          arguments: Spelling.allCases)
    func shadowedSwiftQualifier(_ spelling: Spelling) throws {
        let target = spelling.target
        let type = "Swift.\(spelling.rawValue)"
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            enum PrimitiveLookalikes {
                typealias Int = Swift.Bool
                typealias Bool = Swift.String
                typealias String = Swift.Int
            }

            @TLAModel
            struct ShadowedSwiftQualifier {
                typealias Swift = PrimitiveLookalikes
                var payload: \(type) = \(target.initial)

                @Action mutating func advance() {
                    payload = \(target.successor)
                }
            }
            """
        let plainSource = source.replacingOccurrences(of: "@TLAModel\n", with: "")
            .replacingOccurrences(of: "@Action ", with: "")
        let plainClient = """
            @main struct Probe {
                static func main() {
                    var value = ShadowedSwiftQualifier()
                    print(value.payload)
                    value.advance()
                    print(value.payload)
                }
            }
            """
        let ordinary = try runExternalGeneratedConsumer(files: [("ShadowedSwiftQualifier.swift", plainSource), ("Probe.swift", plainClient)])
        try #require(ordinary.status == 0, "Ordinary Swift control for \(type): \(ordinary.output)")
        try #require(lines(ordinary.output) == target.observed)

        let declaration = try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "ShadowedSwiftQualifier" })
        var sourceAccepted = false
        do {
            let compiled = try CompiledModel(source: source, declarationNamed: "ShadowedSwiftQualifier")
            sourceAccepted = true
            let resolved = try storedType("payload", in: compiled)
            #expect(resolved == target.type, "Ordinary Swift's \(type) has \(target.type) semantics, but the source compiler returned \(resolved).")
        } catch let diagnostic as SourceParseDiagnostic {
            expectQualifierDiagnostic(diagnostic.message, at: diagnostic.source, type: type)
        } catch let diagnostic as CompilationDiagnostic {
            let line = diagnostic.sourceOffset.map { sourceLine(in: declaration.detached.description, at: $0) } ?? ""
            expectQualifierDiagnostic(String(describing: diagnostic), at: line, type: type)
        } catch {
            Issue.record("Source lookup failed for authored \(type): \(error)")
        }

        let client = """
            @main struct Probe {
                static func main() throws {
                    var value = try ShadowedSwiftQualifier.Machine.makeMachine()
                    print(value.state.payload)
                    try value.send(.advance)
                    print(value.state.payload)
                }
            }
            """
        let generated = try runExternalGeneratedConsumer(files: [("ShadowedSwiftQualifier.swift", source), ("Probe.swift", client)])
        if generated.status == 0 {
            #expect(sourceAccepted, "The macro accepted \(type) after the source compiler rejected it.")
            #expect(lines(generated.output) == target.observed)
        } else {
            #expect(!sourceAccepted, "The source compiler accepted \(type) before the external macro failed: \(generated.output)")
            expectQualifierDiagnostic(generated.output, at: generated.output, type: type)
        }
    }

    private func storedType(_ field: String, in compilation: CompiledModel) throws -> CompiledValueType {
        let slot = try #require(compilation.program.layout.variables.first { $0.declaration.name == field })
        return try #require(compilation.program.variableTypes[slot.id])
    }

    private func expectQualifierDiagnostic(_ message: String, at spelling: String, type: String) {
        let errors = lines(message).filter { $0.contains("error:") }
        let diagnostic = (errors.isEmpty ? message : errors.joined(separator: " ")).lowercased()
        let ownershipTerms = ["shadow", "qualifier", "swift module", "module 'swift'", "module \"swift\""]
        let identifiesQualifier = diagnostic.contains("swift") && ownershipTerms.contains(where: diagnostic.contains)
        #expect(identifiesQualifier && (spelling.contains(type) || spelling.contains("typealias Swift")),
                "Expected a diagnostic about the authored \(type) owner. Received: \(message)")
    }

    private func sourceLine(in source: String, at offset: Int) -> String {
        let bytes = Array(source.utf8)
        guard bytes.indices.contains(offset) else { return "" }
        let start = bytes[..<offset].lastIndex(of: 10).map { $0 + 1 } ?? 0
        let end = bytes[offset...].firstIndex(of: 10) ?? bytes.count
        return String(decoding: bytes[start..<end], as: UTF8.self)
    }

    private func lines(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map(String.init)
    }
}
