import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct RandomElementExpressionTests {
    @Test("random selection returns a member and rejects an empty domain")
    func finiteDomain() throws {
        #expect(try evaluateClosed(RandomElement(from: SetExpr<Int>.literal(7)).stateExpr) == .int(7))
        #expect(throws: NativeMachineEvaluationError.emptyRandomElementDomain) {
            try _NativeMachineOperations.randomElement(from: Set<Int>())
        }
    }

    @Test("level-dependent random guard uses generated Swift and renders TLC RandomElement")
    func generatedGuard() throws {
        let machine = try CheckingLevelRandomElementModel.Machine.makeMachine()
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        try context.advanceLevel()
        let successors = try machine.successors(checking: &context)
        #expect(successors.count == 1)
        #expect(successors.first?.machine.state.value == 1)
        let tla = try compiledFixture(CheckingLevelRandomElementModel.self, in: "RandomElementFixtures.swift").render().tlaBundle.tla
        #expect(tla.contains("RandomElement(1..TLCGet(\"level\"))"))
    }

    @Test("an authored random draw gives one member to every oneOf choice of the step")
    func authoredDrawIsStableAcrossRuns() throws {
        var successors: [(choice: Int, drawn: Int)] = []
        try _forEachAuthoredSuccessor(of: (choice: 0, drawn: 0), { model in
            model.choice = try SwiftTLA._oneOf(1...3)
            model.drawn = randomElement(from: Set(1...1_000))
        }, { successors.append($0) })
        #expect(successors.map(\.choice) == [1, 2, 3])
        #expect(Set(successors.map(\.drawn)).count == 1)
        #expect((1...1_000).contains(successors[0].drawn))
    }

    @Test("an authored draw is taken again when an earlier choice leaves the earlier member out of the set")
    func authoredDrawFollowsItsDomain() throws {
        var successors: [(low: Int, drawn: Int)] = []
        try _forEachAuthoredSuccessor(of: (low: 0, drawn: 0), { model in
            model.low = try SwiftTLA._oneOf([0, 100])
            model.drawn = randomElement(from: Set(model.low...(model.low + 9)))
        }, { successors.append($0) })
        #expect(successors.count == 2)
        #expect(successors.allSatisfy { ($0.low...($0.low + 9)).contains($0.drawn) })
    }

    @Test("a value that an earlier run of the step printed at the same call is not printed again")
    func authoredPrintOncePerStep() {
        let scope = _AuthoredRunScope()
        scope.startRun()
        #expect(scope.admits(printing: "1"))
        #expect(scope.admits(printing: "x"))
        scope.startRun()
        #expect(!scope.admits(printing: "1"))
        #expect(scope.admits(printing: "y"))
        #expect(printValue(7))
        #expect(printValue("seven", returning: 7) == 7)
    }

    @Test("a model whose action draws and prints steps through its own method")
    func authoredModel() throws {
        let machine = try AuthoredRandomElementModel.Machine.makeMachine()
        let successors = try machine.successors()
        #expect(Set(successors.map(\.machine.state.chosen)) == [1, 2])
        #expect(Set(successors.map(\.machine.state.drawn)).count == 1)
        #expect(successors.allSatisfy { (10...19).contains($0.machine.state.drawn) })
        let tla = try compiledFixture(AuthoredRandomElementModel.self, in: "RandomElementFixtures.swift").render().tlaBundle.tla
        #expect(tla.contains("RandomElement("))
        #expect(tla.contains("PrintT("))
    }
}
