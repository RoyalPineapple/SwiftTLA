import SwiftTLAGateCore
import SwiftTLAExport
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct OperatorStateDependencyExportTests {
    @Test("nested recursive eager helpers retain every state dependency and compilation terminates")
    func nestedEagerRecursion() throws {
        let source = Parser.parse(source: """
        @TLAModel
        struct NumericDependencyRepro {
            let input: [Int]
            private(set) var progress: [Int] = []
            private(set) var right: [Int] = []
            static func digits(_ count: Int) -> [Int] { count == 0 ? [] : [count] + digits(count - 1) }
            static func merge(_ lhs: [Int], _ rhs: [Int], at: Int) -> [Int] {
                let column = at == lhs.count ? 0 : lhs[at] + rhs[at]
                return at == lhs.count ? [] : [column] + merge(lhs, rhs, at: at + 1)
            }
            func fold(_ values: [Int], count: Int) -> [Int] {
                count == 0 ? [0] : Self.merge(fold(values, count: count - 1), Self.digits(values[count - 1]), at: 0)
            }
            var original: [Int] { fold(input, count: input.count) }
            @Invariant var correct: Bool {
                original == Self.merge(fold(progress, count: progress.count), fold(right, count: right.count), at: 0)
            }
            @Action mutating func advance() throws { try #when(progress.isEmpty); progress.append(1) }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let compilation = try CompiledModel(declaration: declaration).specification
        let invariant = try #require(compilation.semantics.behavior.invariants.first)
        #expect(invariant.loweredQuery == nil)
        let model = try #require(Gate.check(declaration: declaration).model)
        let dependencies = try #require(model.claimDependencies.first { $0.name.swift == "correct" })
        let fields = dependencies.inputs.fields.map { model.fields[$0.index].name.swift }
        #expect(Set(fields) == ["progress", "right"])
        #expect(dependencies.inputs.settings.map { model.settings[$0.index].name.swift } == ["input"])
    }
}
