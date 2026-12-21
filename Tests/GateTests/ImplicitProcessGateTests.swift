import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

struct ImplicitProcessGateTests {
    @Test func aSynchronousRegionCommitsAsOneTurn() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var reserved = false
                private(set) var answered = false
                @Process private mutating func reserve() async throws {
                    reserved = true
                    if reserved { answered = true }
                }
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let process = try #require(model.processes.first)
        let turns = try #require(process.plan?.turns)
        #expect(turns.count == 1)
        #expect(turns.first?.isImplicit == true)
        let action = try #require(model.actions.first)
        #expect(action.body.contains { if case .assign(let field, _, _) = $0 { field.index == 0 } else { false } })
        #expect(action.body.contains { if case .branch = $0 { true } else { false } })
    }

    @Test func anExplicitBoundarySeparatesTwoSynchronousRegions() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var count = 0
                @Process private mutating func reserve() async throws {
                    count = 1
                    let result = try await named()
                    count = result + 2
                    count += 1
                }
                @Step private func named() -> Int { 4 }
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let turns = try #require(model.processes.first?.plan?.turns)
        #expect(turns.map(\.isImplicit) == [true, false, true])
        #expect(turns[1].name == "named")
        #expect(turns[2].inputs.map(\.name) == ["result"])
    }
}

extension ImplicitProcessGateTests {
    @Test func aCapturedLocalShadowsModelStorageAcrossAnAwait() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var saved = 99
                private(set) var observed = 0
                @Process private mutating func reserve() async throws {
                    let saved = 7
                    observed = saved
                    try await named()
                    observed = saved + 1
                }
                @Step private func named() {}
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let plan = try #require(model.processes.first?.plan)
        let slot = try #require(plan.locals.first)
        #expect(slot.type == .int)
        #expect(slot.field.index != 0)
        #expect(plan.turns[0].captures.map(\.field) == [slot.field])
        #expect(plan.turns[0].inputs.isEmpty)
        #expect(plan.turns[0].bindings.isEmpty)
        #expect(plan.turns[2].inputs.map(\.name) == ["saved"])
        let final = try #require(model.actions.last)
        #expect(final.body.contains { statement in
            if case .local(_, let value, _) = statement, value.readFields.contains(slot.field.index) { return true }
            return false
        })
        #expect(!final.body.flatMap(\.expressions).contains { $0.readFields.contains(0) })
    }

    @Test func aSynchronousSuffixIsPartOfEachResumedBranch() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var first = false
                private(set) var second = false
                @Process private mutating func reserve() async throws {
                    let go = try await decide()
                    if go {
                        try await named()
                        first = true
                    }
                    second = true
                }
                @Step private func decide() -> Bool { true }
                @Step private func named() {}
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let updatingFirst = try #require(model.actions.first { action in
            action.body.contains { if case .assign(let field, _, _) = $0 { field.index == 0 } else { false } }
        })
        #expect(updatingFirst.body.contains { if case .assign(let field, _, _) = $0 { field.index == 1 } else { false } })
    }

    @Test func aGuardDoesNotSplitTheResumedRegion() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var count = 0
                @Process private mutating func reserve() async throws {
                    let accepted = try await decide()
                    count = 1
                    guard accepted else { return }
                    count = 2
                }
                @Step private func decide() -> Bool { true }
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let turns = try #require(model.processes.first?.plan?.turns)
        #expect(turns.count == 2)
        #expect(turns.last?.isImplicit == true)
        #expect(model.actions.last?.body.contains { if case .branch = $0 { true } else { false } } == true)
    }

    @Test func aSynchronousRangeDoesNotBecomeSeparateTurns() {
        let source = """
            @TLAModel struct Ticket {
                private(set) var count = 0
                @Process private mutating func reserve() async throws {
                    for i in 0..<2 { count += 1 }
                }
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("Each iteration of a process loop must await a step") })
    }
}

extension ImplicitProcessGateTests {
    @Test func aRegionCarriesEachLiveLocalToItsLaterUser() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var observed = 0
                private(set) var answered = false
                @Process private mutating func reserve() async throws {
                    let count = 7
                    let ready = true
                    let adjusted = count + 1
                    try await named()
                    observed = count + adjusted
                    answered = ready
                }
                @Step private func named() {}
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let plan = try #require(model.processes.first?.plan)
        #expect(plan.locals.map(\.type) == [.int, .bool, .int])
        #expect(plan.turns[0].captures.map(\.path) == [[0], [1, 0], [1, 1]])
        #expect(plan.turns[2].inputs.map(\.name) == ["count", "ready", "adjusted"])
    }

    @Test func aRequestCarriesItsLivePrefixLocalWithoutAnExtraTurn() throws {
        let source = """
            @TLAModel struct Inventory {
                private(set) var total = 0
                @Action mutating func reserve(@In(1...7) count: Int) -> Int {
                    total += count
                    return count
                }
            }
            @TLAModel struct Ticket {
                @Linked var inventory = Inventory()
                private(set) var observed = 0
                @Process private mutating func reserve() async throws {
                    let count = 7
                    let accepted = try await inventory.reserve(count: count)
                    observed = count + accepted
                }
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Ticket" })
        let process = try #require(model.processes.first)
        let plan = try #require(process.plan)
        #expect(plan.turns.count == 2)
        let request = try #require(plan.turns.first?.call)
        let capture = try #require(plan.turns.first?.captures.first)
        #expect(request.result != capture.field)
        #expect(plan.turns[0].inputs.isEmpty)
        #expect(plan.turns[0].bindings.isEmpty)
        #expect(plan.turns[0].completed.contains { statement in
            if case .assign(let field, let value, _) = statement, field == process.position,
               case .enumCase(1, _) = value.kind { return true }
            return false
        })
        #expect(plan.turns[1].inputs.map(\.name).sorted() == ["accepted", "count"])
    }
}

extension ImplicitProcessGateTests {
    @Test func aLoopBackEdgeJoinsItsSynchronousSuffixAndPrefix() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var count = 0
                @Process private mutating func reserve() async throws {
                    while true {
                        count = 1
                        try await named()
                        count = 2
                    }
                }
                @Step private func named() {}
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let resumed = try #require(model.actions.first { action in
            action.body.contains { if case .assign(_, let value, _) = $0, case .int(2) = value.kind { true } else { false } }
        })
        #expect(resumed.body.contains { if case .assign(_, let value, _) = $0, case .int(1) = value.kind { true } else { false } })
    }
}

extension ImplicitProcessGateTests {
    @Test func aConditionalRequestUsesOneChosenArgumentAndOneResumption() throws {
        let source = """
            @TLAModel struct Meter {
                private(set) var total = 0
                @Action mutating func measure(@In(1...4) sample: Int) -> Int {
                    total += sample
                    return sample
                }
            }
            @TLAModel struct Ticket {
                @Linked var meter = Meter()
                private(set) var first = 0
                private(set) var second = 0
                private(set) var finished = false
                @Process private mutating func read() async throws {
                    let sample = 2
                    let answer = try await meter.measure(sample: sample)
                    first = answer
                    if answer == 2 {
                        second = try await meter.measure(sample: sample + 1)
                    } else {
                        second = try await meter.measure(sample: sample + 2)
                    }
                    finished = true
                }
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Ticket" })
        let process = try #require(model.processes.first)
        let plan = try #require(process.plan)
        #expect(plan.turns.count == 3)
        #expect(plan.turns.compactMap(\.call).count == 2)
        #expect(plan.turns[1].completed.contains { statement in
            if case .assign(let field, let value, _) = statement, field == process.position,
               case .enumCase(2, _) = value.kind { return true }
            return false
        })
        let secondRequest = model.actions[process.steps[1]]
        let first = try #require(model.fields.firstIndex { $0.name.swift == "first" })
        #expect(secondRequest.body.contains { if case .assign(let field, _, _) = $0 { field.index == first } else { false } })
        let final = model.actions[process.steps[2]]
        for name in ["second", "finished"] {
            let index = try #require(model.fields.firstIndex { $0.name.swift == name })
            #expect(final.body.contains { if case .assign(let field, _, _) = $0 { field.index == index } else { false } })
        }
    }

    @Test func anEarlyReturnChoosesWhetherTheNamedStepIsReached() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var accepted = false
                private(set) var finished = false
                @Process private mutating func read() async throws {
                    guard accepted else { return }
                    finished = true
                    try await named()
                }
                @Step private func named() {}
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let plan = try #require(model.processes.first?.plan)
        #expect(plan.turns.count == 2)
        #expect(plan.turns[0].isImplicit)
        #expect(plan.turns[0].resultKind == .boolean)
        #expect(plan.turns[0].otherwise != nil)
    }

    @Test func aStateDependentAlternativeWithoutOneResolvedRequestIsRefused() {
        let source = """
            @TLAModel struct Ticket {
                private(set) var accepted = false
                @Process private mutating func read() async throws {
                    if accepted { try await named() }
                }
                @Step private func named() {}
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("A branch that contains an await tests a Bool kept by the process") })
    }
}

extension ImplicitProcessGateTests {
    @Test func waitingStorageDoesNotCaptureAnAuthoredFieldOrLiveLocal() throws {
        let source = """
            @TLAModel struct Inventory {
                private(set) var total = 0
                @Action mutating func reserve(@In(1...4) count: Int) -> Int {
                    total += count
                    return count
                }
            }
            @TLAModel struct Ticket {
                @Linked var inventory = Inventory()
                @TLAName("process_waiting") private(set) var recorded = 0
                private(set) var process_waiting_ = 0
                @Process private mutating func read() async throws {
                    let waiting = 3
                    let accepted = try await inventory.reserve(count: waiting)
                    recorded = waiting
                    process_waiting_ = accepted
                }
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Ticket" })
        let plan = try #require(model.processes.first?.plan)
        let waiting = try #require(plan.waiting)
        let name = try #require(plan.waitingStorageName)
        #expect(name != "process_waiting")
        #expect(name != "process_waiting_")
        #expect(!plan.locals.map(\.storageName).contains(name))
        #expect(model.fields[waiting.index].name.tla == name)
        #expect(Set(model.fields.map(\.name.swift)).count == model.fields.count)
    }
}
