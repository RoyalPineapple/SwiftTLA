import Testing

/// A model is declared in one file and first used in another, inside a generic call.
struct CrossFileMachineConformanceTests {
    /// The state's conformances come from a macro. The machine's conformance must not depend on
    /// which file asks for them first.
    @Test("A machine conforms when its first use is a generic call in another file")
    func machineConformsWhenFirstUsedInsideAGenericCallInAnotherFile() throws {
        let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        enum CrossFileChoice {
            struct State {
                var value: Int = 0
            }

            enum Action: Hashable, Sendable {
                case choose(branch: Int)
            }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    Do(Action.Label.choose, over: Set<Int>([1, 2])) { branch in
                        Choose(1...3) { selected in
                            Assign(state.value, to: selected.expr)
                        }
                    }
                    Constraint(state.value <= 2)
                }
            }
        }

        @TLAModel
        enum CrossFileConfiguredChoice {
            struct Configuration {
                @TLADomain(IntRange(1, through: 3)) let limit: Int
            }

            struct State {
                var value: Int = 0
            }

            enum Action: Hashable, Sendable {
                case choose(branch: Int)
            }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
                    Do(Action.Label.choose, over: Set<Int>([1, 2])) { branch in
                        Choose(1...3) { selected in
                            Assign(state.value, to: selected.expr)
                        }
                    }
                    Constraint(state.value <= config.limit)
                }
            }
        }
        """#
        let client = #"""
        import SwiftTLA

        func reachedValues() throws -> Set<Int> {
            let graph = try ReachabilityGraph(initialMachines: CrossFileChoice.Machine.initialMachines(), maximumStates: 4)
            let reached = Set(graph.transitions.keys.map(\.state.value))
            var pending = try CrossFileChoice.Machine.initialMachines()
            var seen: Set<CrossFileChoice.Machine.Snapshot> = []
            while let machine = pending.popLast() {
                guard seen.insert(machine.snapshot).inserted else { continue }
                pending.append(contentsOf: try machine.successors().filter { $0.machine.state.value <= 2 }.map(\.machine))
            }
            return seen.count == reached.count ? reached : []
        }

        func configuredReachedValues() throws -> Set<Int> {
            let initial = try CrossFileConfiguredChoice.Machine.initialMachines(configuration: .init(limit: 2))
            let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 4)
            let reached = Set(graph.transitions.keys.map(\.state.value))
            var pending = try CrossFileConfiguredChoice.Machine.initialMachines(configuration: .init(limit: 2))
            var seen: Set<CrossFileConfiguredChoice.Machine.Snapshot> = []
            while let machine = pending.popLast() {
                guard seen.insert(machine.snapshot).inserted else { continue }
                pending.append(contentsOf: try machine.successors().filter { $0.machine.state.value <= 2 }.map(\.machine))
            }
            return seen.count == reached.count ? reached : []
        }

        @main
        struct CrossFileClient {
            static func main() throws {
                print(try reachedValues().sorted(), try configuredReachedValues().sorted())
            }
        }
        """#
        // The client comes first, so its job is the first to ask for the model's conformances.
        let result = try runExternalGeneratedConsumer(files: [("Client.swift", client), ("Model.swift", model)])

        #expect(result.status == 0, Comment(rawValue: result.output))
        #expect(result.output.contains("[0, 1, 2] [0, 1, 2]"), Comment(rawValue: result.output))
    }
}
