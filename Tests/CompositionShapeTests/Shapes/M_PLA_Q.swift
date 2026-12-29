import SwiftTLA
import SwiftTLAMacros

// process=yes inner=linked Bell heldLink=await Svc from process
@Fair @TLAModel
struct M_PLA_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    private(set) var innerHeard = false
    private(set) var reply = false
    @Linked var inner = Bell()
    @Linked var svc: Svc
    @Action mutating func ring() throws -> Bool {
        try $inner.send(.ring)
        rung = true
        return rung
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
    @Outputs(of: \Self.$inner)
    private mutating func innerSaid(_ output: Bell.Output) {
        switch output {
        case .rang:
            innerHeard = true
        }
    }
    @Process private static func run() async throws {
        let answer = try await svc.ask()
        try await finish(answer)
    }
    @Step private mutating func finish(_ answer: Bool) throws {
        try #when(rung && innerHeard)
        reply = answer
        outputs.done()
    }
}
