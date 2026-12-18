import SwiftTLA
import SwiftTLACompiler
import Testing

@Suite("@In on a configuration field states its values as @In on a parameter does")
struct ConfigurationInDomainTests {
    @Test("@In(0...2) on a configuration field explores the graph that @TLADomain explores", arguments: 0...2)
    func sameGraphAsFormalDomain(route: Int) throws {
        let written = try InRouteCounter.Machine.makeMachine(configuration: .init(route: route))
            .checkReport(properties: [.withinRoute], checkDeadlock: false, maximumStates: 10)
        let formal = try FormalDomainRouteCounter.Machine.makeMachine(configuration: .init(route: route))
            .checkReport(properties: [.withinRoute], checkDeadlock: false, maximumStates: 10)
        // UNVERIFIED: route + 1 states, 0 through route, by hand.
        #expect(written.context.traversal?.distinctStates == route + 1)
        #expect(written.context.traversal?.distinctStates == formal.context.traversal?.distinctStates)
        guard case .exhausted = written.outcome, case .exhausted = formal.outcome else {
            Issue.record("Expected both graphs to be exhausted without a violation")
            return
        }
    }

    @Test("a configuration value outside @In is refused, as outside @TLADomain")
    func refusesValueOutsideDomain() {
        #expect(throws: (any Error).self) { _ = try InRouteCounter.Configuration(route: 3) }
        #expect(throws: (any Error).self) { _ = try FormalDomainRouteCounter.Configuration(route: 3) }
    }

    @Test("@In(\\Self.nodes) takes the members of an earlier configuration field")
    func keyPathToEarlierField() throws {
        let machine = try InLeaderElection.Machine.makeMachine(configuration: .init(nodes: [1, 2], leader: 2))
        let report = try machine.checkReport(properties: [.leaderIsANode], checkDeadlock: false, maximumStates: 10)
        // UNVERIFIED: not elected, then elected.
        #expect(report.context.traversal?.distinctStates == 2)
        #expect(throws: (any Error).self) { _ = try InLeaderElection.Configuration(nodes: [1, 2], leader: 3) }
    }

    @Test("the reader names what is wrong with @In on a model field", arguments: [
        ("@In([\"a\"]) let route: Int", "The values in `@In` on 'route' are a finite collection of the field's type."),
        ("@In(\\Self.later) let route: Int\n    let later: Set<Int>", "names an earlier configuration field"),
        ("let route: Int\n    @In(0...2) private(set) var extra = 0", "A state `var` starts at its value")
    ])
    func rejectsMisplacedOrMistypedDomain(fields: String, message: String) {
        let source = """
            @TLAModel
            struct Misdeclared {
                \(fields)
                private(set) var value = 0
                @Action mutating func stay() throws { try require(value == 0) }
            }
            """
        do {
            _ = try CompiledModel(fixtureSource: source, declarationNamed: "Misdeclared")
            Issue.record("A model with a misdeclared @In compiled")
        } catch {
            #expect(String(describing: error).contains(message), "\(error)")
        }
    }
}
