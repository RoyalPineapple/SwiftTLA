@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

@Suite("Process counter lowering")
struct ProcessCounterLoweringTests {
    @Test("with several processes, each process gets its own position and each turn belongs to its own process")
    func eachTurnUsesItsOwnPosition() throws {
        let source = """
        @TLAModel
        struct Pair {
            private(set) var x = 0
            @Process private static func left() async throws { try await a() }
            @Process private static func right() async throws { try await b() }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b() { x = 2 }
        }
        """
        let lowered = try CompiledModel(source: source, declarationNamed: "Pair").parsedSpecification.loweredSourceModel()

        let counters = lowered.variables.filter { $0.origin == .programCounter }.map(\.name)
        #expect(counters == ["position_left", "position_right"])

        // A turn runs the author's step and moves the position of the process it names; the emitter picks the
        // field by that process. So each step must name the process that awaits it.
        let owners = Dictionary(uniqueKeysWithValues: lowered.actions.compactMap { action in
            Self.turn(in: action.body).map { (action.name, $0.position) }
        })
        #expect(owners == ["a": .process(0, turn: 0), "b": .process(1, turn: 0)])

        // Only the shared ending reads every position: the model stops once both processes have finished.
        let endings = lowered.actions.filter(\.isTermination)
        #expect(endings.count == 1)
    }

    private static func turn(in body: ActionExpr) -> AuthoredTurn? {
        switch body {
        case .authoredTurn(let turn): turn
        case .and(let lhs, let rhs): turn(in: lhs) ?? turn(in: rhs)
        case .existsAction(_, _, let body), .define(_, _, let body): turn(in: body)
        default: nil
        }
    }
}
