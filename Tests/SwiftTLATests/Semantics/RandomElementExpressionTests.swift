import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct RandomElementExpressionTests {
    @Test("random selection returns a member and rejects an empty domain")
    func finiteDomain() throws {
        #expect(try evaluateClosed(.randomElement(.setLiteral([.int(7)]))) == .int(7))
        #expect(throws: NativeMachineEvaluationError.emptyRandomElementDomain) {
            try _NativeMachineOperations.randomElement(from: Set<Int>())
        }
    }

    @Test("Every member of the second choice is tried for every earlier choice")
    func authoredChoices() throws {
        let machine = try AuthoredPairChoiceModel(configuredWith: .init())
        let successors = try machine.successors()
        #expect(successors.count == 20)
        for choice in 1...2 {
            let matching = successors.filter { $0.machine.chosen == choice }
            #expect(Set(matching.map(\.machine.drawn)) == Set(10...19))
        }
        let tla = try CheckedTurn(machine: AuthoredPairChoiceModel.self, in: "RandomElementFixtures.swift").bundle.tla
        #expect(!tla.contains("RandomElement("))
        #expect(!tla.contains("PrintT("))
    }

    @Test("A second domain can depend on the first choice")
    func dependentChoices() throws {
        var successors: [(low: Int, drawn: Int)] = []
        try _forEachAuthoredSuccessor(of: (low: 0, drawn: 0), { model, choices, _ in
            model.low = try SwiftTLA._oneOf([0, 100], choices: choices)
            model.drawn = try SwiftTLA._oneOf(Set(model.low...(model.low + 9)), choices: choices)
        }, { model, _ in successors.append(model) })
        #expect(successors.count == 20)
        #expect(Set(successors.map(\.drawn)) == Set(0...9).union(100...109))
        #expect(successors.allSatisfy { ($0.low...($0.low + 9)).contains($0.drawn) })
    }

    @Test("An action cannot draw a hidden value or print while checking", arguments: [
        "randomElement(from: Set([1, 2]))", "printValue(n, returning: n)", "TLCComparison.record(n, returning: n)"
    ])
    func refusesHiddenEffects(_ expression: String) throws {
        let source = """
            @TLAModel struct Hidden {
                private(set) var n = 0
                @Action mutating func update() { n = \(expression) }
            }
            """
        #expect(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source, declarationNamed: "Hidden")
        }
    }
}
