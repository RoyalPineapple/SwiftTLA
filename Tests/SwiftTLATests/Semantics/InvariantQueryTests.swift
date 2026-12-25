import Foundation
@_spi(Checking) import SwiftTLA
import SwiftTLAMacros
import Testing

@TLAModel
private struct ReservationProgress {
    private(set) var completed = false

    @Process private static func run() async throws {
        try await finish()
    }

    @Step private mutating func finish() { completed = true }
    @Invariant var consistent: Bool { (position == .finished) == completed }
    @Invariant var validValue: Bool { !completed || completed }
}

@TLAModel
private struct QueryInputs {
    let capacity: Int
    private(set) var count = 0

    @Action mutating func add() throws {
        try #when(count < capacity)
        count += 1
    }

    private var remaining: Int { capacity - count }
    @TLAName("CheckLimit") @Invariant var fits: Bool { remaining >= 0 }
    @Invariant var canAdd: Bool { isEnabled(.action(.add)) }
    @Constraint var admitted: Bool { count <= capacity }
}

@TLAModel
private struct PartialQuery {
    private(set) var denominator = 0
    @Invariant var zero: Bool { denominator == 0 }
    @Invariant var partial: Bool { 1 / denominator > 0 }
}

struct InvariantQueryTests {
    @Test func positionBelongsToTheSnapshot() throws {
        var machine = try ReservationProgress.Machine.makeMachine()
        let start = machine.snapshot
        #expect(start.state.satisfies(.validValue))
        #expect(try start.satisfies(.consistent))
        try machine.step(.finish)
        #expect(try machine.satisfies(.consistent))
        #expect(try machine.snapshot.satisfiesAll)
        #expect(try start.satisfiesAll)
        #expect(start.state != machine.state)
    }

    @Test func selectedGetterDoesNotEvaluateAnotherClaim() throws {
        let machine = try PartialQuery.Machine.makeMachine()
        #expect(PartialQuery.State().satisfies(.zero))
        #expect(PartialQuery().satisfies(.zero))
        #expect(try machine.snapshot.satisfies(.zero))
        #expect(try machine.satisfies(.zero))
    }

    #if os(macOS) || os(Linux)
    @Test func selectingThePartialGetterStillTraps() async {
        await #expect(processExitsWith: .failure) {
            _ = PartialQuery.State(denominator: 0).satisfies(.partial)
        }
    }
    #endif

    @Test func availabilityAndConfiguration() throws {
        let one = QueryInputs.Configuration(capacity: 1)
        let outside = QueryInputs.State(count: 2)
        #expect(!outside.satisfies(.fits, configuration: one))
        #expect(outside.satisfies(.fits, configuration: .init(capacity: 2)))
        var machine = try QueryInputs.Machine.makeMachine(configuration: one)
        let original = machine.snapshot
        #expect(try machine.satisfies(.canAdd))
        #expect(try machine.satisfiesAll)
        #expect(machine.snapshot == original)
        try machine.send(.add)
        let full = machine.snapshot
        #expect(try !machine.satisfies(.canAdd))
        #expect(try !machine.satisfiesAll)
        #expect(try full.satisfies(.fits, configuration: one))
        #expect(try machine.violatedInvariants(atLevel: 1) == [.canAdd])
        #expect(Set([machine.snapshot, original, full]).count == 2)
    }

    @Test func publicClient() throws {
        let package = packageRoot().appendingPathComponent("Tests/Fixtures/GeneratedMachineDocumentation")
        let models = try String(contentsOf: package.appendingPathComponent("Sources/GeneratedMachineDocumentation/Seat.swift"), encoding: .utf8)
        let examples = try String(contentsOf: package.appendingPathComponent("Sources/GeneratedMachineDocumentation/ReservationExamples.swift"),
            encoding: .utf8)
        let client = """
            @_spi(Checking) import SwiftTLA
            @main struct Client {
                static func main() throws {
                    precondition(Seat.State().satisfiesAll)
                    precondition(!Seat.State(booked: [1, 2]).satisfies(.oneSeat))
                    let model = Seat(pending: [1], booked: [2])
                    precondition(model.satisfies(.oneSeat) && !model.satisfiesAll)
                    var machine = try BookableSeat.Machine.makeMachine()
                    try machine.send(.book)
                    guard try machine.snapshot.satisfies(.oneSeat), try machine.satisfiesAll else { fatalError() }
                    let state = CapacityLimit.State(booked: [1, 2])
                    precondition(!state.satisfies(.withinCapacity, configuration: .init(capacity: 1)))
                    precondition(state.satisfies(.withinCapacity, configuration: .init(capacity: 2)))
                }
            }
            """
        let run = try runExternalGeneratedConsumer(files: [("Seat.swift", models), ("Bookings.swift", examples), ("Client.swift", client)])
        try #require(run.status == 0, "\(run.output)")
    }

    @Test(arguments: [false, true])
    func oneGetterMutation(mutated: Bool) throws {
        let source = #"""
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros
            @TLAModel struct Booking {
                private(set) var sales = 0
                @Action mutating func sell() throws { try #when(sales == 0); sales += 1 }
                @TLAName("OnlyOne") @Invariant var one: Bool { sales <= 1 }
            }
            @main struct Client {
                static func main() throws { try verify(expected: \#(!mutated)) }

                static func verify(expected: Bool) throws {
                    let model = Booking(sales: 1)
                    precondition(model.one == expected && model.satisfies(.one) == expected)
                    precondition(Booking.State(sales: 1).satisfies(.one) == expected)
                    var machine = try Booking.Machine.makeMachine()
                    let report = try machine.checkReport(properties: [.OnlyOne], checkDeadlock: false, maximumStates: 4)
                    try machine.send(.sell)
                    guard try machine.satisfies(.one) == expected, try machine.snapshot.satisfies(.one) == expected else { fatalError() }
                    if expected {
                        guard case .exhausted = report.outcome else { fatalError(report.description) }
                    } else {
                        guard case .counterexample(let witness) = report.outcome, witness.trace.count == 2,
                              case .invariant(.OnlyOne)? = witness.violations.first,
                              witness.trace.last?.state == machine.snapshot else { fatalError(report.description) }
                    }
                }
            }
            """#
        let run = try runExternalGeneratedConsumer(mutated ? source.replacingOccurrences(of: "sales <= 1", with: "sales < 1") : source)
        try #require(run.status == 0, "\(run.output)")
    }

    @Test func wrongReceiversAndWrongKindsDoNotCompile() throws {
        let source = #"""
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros
            @TLAModel struct Configured {
                let maximum: Int
                private(set) var count = 0
                @Action mutating func add() { count += 1 }
                @Invariant var below: Bool { count < maximum }
                @Invariant var ready: Bool { isEnabled(.action(.add)) }
                @Reachable var goal: Bool { count == maximum }
                @Temporal var live: TemporalProperty { .eventually(count == maximum) }
            }
            @TLAModel struct Other {
                private(set) var count = 1
                @Invariant var below: Bool { count < 10 }
            }
            @TLAModel struct Worker {
                private(set) var done = false
                @Process private static func run() async throws { try await finish() }
                @Step private mutating func finish() { done = true }
                @Invariant var complete: Bool { done == (position == .finished) }
                @Invariant var known: Bool { done || !done }
            }
            @main struct Client {
                static func main() {
                    let state = Configured.State()
                    let config = Configured.Configuration(maximum: 1)
                    _ = state.satisfies(.below)
                    _ = state.satisfies(.ready, configuration: config)
                    _ = state.satisfies(.goal, configuration: config)
                    _ = state.satisfies(.live, configuration: config)
                    _ = state.satisfies(Other.Invariant.below, configuration: config)
                    _ = state.satisfiesAll(configuration: config)
                    _ = Worker.State().satisfies(.complete)
                }
            }
            """#
        let build = try runExternalGeneratedConsumer(files: [("InvalidQueries.swift", source)], run: false)
        try #require(build.status != 0)
        for (index, line) in source.components(separatedBy: "\n").enumerated() where line.contains("_ = ") {
            #expect(build.output.contains("InvalidQueries.swift:\(index + 1):"), "\(line)\n\(build.output)")
        }
    }
}
