import Testing

struct ProcessClientBoundaryTests {
    private func processSource(asyncTurn: Bool, alreadyUnavailable: Bool = false) -> String {
        let turn = asyncTurn ? """
            mutating func advance() {}

            mutating func addOne() async {
                await increment()
            }

            mutating func increment() { count += 1 }
            """ : "mutating func advance() { count += 1 }"
        let process = asyncTurn ? "@SwiftTLAMacros.Process" : "@Process"
        let availability = alreadyUnavailable ? #"@available(*, unavailable, message: "Authored process boundary.") "# : ""
        return """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        public struct ClientCounter {
            public var count = 0

            public init() {}

            \(availability)\(process)("Count") public mutating func run() async {
                await advance()\(asyncTurn ? "\n        await addOne()" : "")
                await finish()
            }

            \(turn)

            func finish() {}

            public func label() async -> String { "counter" }
        }
        """
    }

    @Test("External clients send generated turns and can still call ordinary async methods",
          arguments: [false, true])
    func generatedProcessRemainsCallable(asyncTurn: Bool) throws {
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() async throws {
                    let label = await ClientCounter().label()
                    precondition(label == "counter")
                    var machine = try ClientCounter.Machine.makeMachine()
                    let enabled = try machine.enabledActions()
                    precondition(enabled == [.advance])
                    try machine.send(.advance)
                    precondition(machine.state.count == \(asyncTurn ? 0 : 1))
                    for _ in 0..<3 {
                        let next = try machine.enabledActions()
                        if next == [.Terminating] { break }
                        precondition(next.count == 1)
                        try machine.send(next[0])
                    }
                    let remaining = try machine.enabledActions()
                    precondition(remaining == [.Terminating] && machine.state.count == 1)
                    print("generated turn committed")
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Counter.swift", processSource(asyncTurn: asyncTurn)),
            ("Client.swift", client)])
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("generated turn committed"))
    }

    @Test("External clients are diagnosed when they invoke the authored process directly",
          arguments: [false, true])
    func directProcessInvocationIsUnavailable(asyncTurn: Bool) throws {
        try expectUnavailableProcess(asyncTurn: asyncTurn, alreadyUnavailable: false,
            message: "Run the process through the generated Machine.")
    }

    @Test("An authored universal unavailability retains its diagnostic")
    func preservesAuthoredUnavailability() throws {
        try expectUnavailableProcess(asyncTurn: false, alreadyUnavailable: true, message: "Authored process boundary.")
    }

    private func expectUnavailableProcess(asyncTurn: Bool, alreadyUnavailable: Bool, message: String) throws {
        let client = #"""
            @main struct Client {
                static func main() async {
                    var authored = ClientCounter()
                    await authored.run()
                    print("authored process returned \(authored.count)")
                }
            }
            """#
        // If a compiler accepts the call, the harness runs it in a disposable process.
        // The synchronous turn's generated async overload can trap there.
        let source = processSource(asyncTurn: asyncTurn, alreadyUnavailable: alreadyUnavailable)
        let result = try runExternalGeneratedConsumer(files: [("Counter.swift", source), ("Client.swift", client)])
        #expect(result.status != 0, "\(result.output)")
        #expect(result.output.contains("'run()' is unavailable: \(message)"), "\(result.output)")
        #expect(result.output.contains("await authored.run()"), "\(result.output)")
        if alreadyUnavailable {
            #expect(!result.output.contains("Run the process through the generated Machine."), "\(result.output)")
        }
    }

    @Test("A disabled guard has no edge while an enabled no-op has a labeled self-loop")
    func disabledGuardAndEnabledNoOp() throws {
        let source = #"""
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct GuardBoundary {
                var value: Int = anyOf(0...1)

                @Action("guarded") mutating func guarded() throws { try require(value == 1) }
                @Action("idle") mutating func idle() {}
            }

            @main struct Client {
                static func main() throws {
                    for value in 0...1 {
                        var machine = try GuardBoundary.Machine.makeMachine(.init(value: value))
                        let before = machine.snapshot
                        let expected: Set<GuardBoundary.Action> = value == 0 ? [.idle] : [.guarded, .idle]
                        let enabled = try machine.enabledActions()
                        precondition(Set(enabled) == expected)
                        let guarded = try machine.isEnabled(.guarded)
                        let idle = try machine.isEnabled(.idle)
                        precondition(guarded == (value == 1) && idle)

                        let report = try machine.checkReport(properties: [], checkDeadlock: true, maximumStates: 2)
                        guard case .exhausted(let graph) = report.outcome else {
                            preconditionFailure("Expected the checker to exhaust the one-state graph")
                        }
                        precondition(graph.transitions.count == 1 && graph.deadlockedStates.isEmpty)
                        let edges = graph.transitions[before] ?? []
                        precondition(edges.count == expected.count)
                        precondition(Set(edges.map(\.action)) == expected)
                        precondition(edges.allSatisfy { $0.target == before })

                        if value == 0 {
                            do {
                                try machine.send(.guarded)
                                preconditionFailure("The disabled action committed")
                            } catch GeneratedMachineError.noMatchingSuccessor {}
                        } else {
                            try machine.send(.guarded)
                        }
                        precondition(machine.snapshot == before)
                        try machine.send(.idle)
                        precondition(machine.snapshot == before)
                    }
                    print("disabled guard and enabled no-op distinguished")
                }
            }
            """#
        let result = try runExternalGeneratedConsumer(source)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("disabled guard and enabled no-op distinguished"))
    }
}
