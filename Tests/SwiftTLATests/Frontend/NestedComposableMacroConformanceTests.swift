@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

@Suite(.serialized)
struct NestedComposableMacroConformanceTests {
    @Test("Parameterized execution retains every choice while exploration applies constraints")
    func parameterizedChoicesRetainRawAndConstrainedEdges() throws {
        let graph = try ReachabilityGraph(
            initialMachines: ConstrainedParameterizedChoice.initialMachines(), maximumStates: 4)
        #expect(Set(graph.transitions.keys.map(\.value)) == [0, 1, 2])
        #expect(graph.safetyViolations.isEmpty)

        var pending = try ConstrainedParameterizedChoice.initialMachines()
        var visited: Set<ConstrainedParameterizedChoice> = []
        while let machine = pending.popLast() {
            guard visited.insert(machine.snapshot).inserted else { continue }
            let raw = try machine.successors()
            #expect(raw.count == 6)
            let rawEdges = raw.map { ($0.action, $0.machine.value) }
            for branch in [1, 2] {
                for selected in 1...3 {
                    #expect(rawEdges.contains { $0.0 == .choose(branch: branch) && $0.1 == selected })
                }
            }
            #expect(rawEdges.filter { $0.1 == 3 }.count == 2)

            let retained = rawEdges.filter { $0.1 <= 2 }
            let checked = try #require(graph.transitions[machine.snapshot])
            #expect(checked.count == 4)
            #expect(retained.count == checked.count)
            for edge in retained {
                #expect(checked.contains { $0.action == edge.0 && $0.target.value == edge.1 })
            }
            pending.append(contentsOf: raw.filter { $0.machine.value <= 2 }.map(\.machine))
        }
        #expect(visited.count == 3)
    }

    @Test("Nested machine and actor expose matching typed execution")
    func nestedMachineAndActorShareExecution() async throws {
        var machine = try NestedComposedCounter(configuredWith: .init())
        let actor = try await NestedComposedCounter.Actor()

        let machineBefore = machine
        try machine.send(.advance)
        let machineAfter = machine
        try await actor.send(.advance)
        #expect(machineBefore.count == 0)
        #expect(machineAfter.count == 1)
        #expect(try machine.enabledActions() == [.advance])
        #expect((await actor.state).count == 1)
    }

    @Test("Three-parameter action identity survives value and actor execution")
    func threeParameterIdentityRemainsDistinctAcrossExecutionSurfaces() async throws {
        let first = EndToEndThreeParameterActionMachine.Action.transfer(source: 1, destination: 10, amount: 100)
        let selected = EndToEndThreeParameterActionMachine.Action.transfer(source: 2, destination: 20, amount: 200)
        let available = try EndToEndThreeParameterActionMachine(configuredWith: .init()).enabledActions()
        let actor = try await EndToEndThreeParameterActionMachine.Actor()

        #expect(first != selected)
        #expect(Set(available).count == 8)
        #expect(available.contains(first))
        #expect(available.contains(selected))
        var machine = try EndToEndThreeParameterActionMachine(configuredWith: .init())
        try machine.send(selected)
        #expect(machine.value == 222)
        try await actor.send(selected)
        #expect(await actor.state == machine)
    }

    @Test("Generated application surfaces satisfy Sendable")
    @MainActor
    func generatedApplicationSurfacesAreSendable() {
        requireSendable(NestedComposedCounter.self)
        requireSendable(NestedComposedCounter.Actor.self)
        requireSendable(NestedComposedCounter.Action.self)
        requireSendable(ConfiguredLocalFamilyModel.self)
    }

    @Test("@TLAModel rejects reference-typed state")
    func modelWithReferenceStateDoesNotTypeCheck() throws {
        // A missing binding also fails in swiftc. Require the gate's actual reason at the stored field.
        func check(_ declaration: String) throws -> (status: Int32, output: String) {
            try runGateOnly(files: [("Holder.swift", """
            import SwiftTLA
            import SwiftTLAMacros
            @TLAModel
            struct Holder {
                \\(declaration)
                private(set) var value: Payload = Payload(count: 0)
                @Action mutating func step() { value = Payload(count: value.count + 1) }
            }
            """)])
        }
        let allowed = try check("struct Payload { var count: Int }")
        try #require(allowed.status == 0, "\\(allowed.output)")
        let rejected = try check("final class Payload { var count: Int; init(count: Int) { self.count = count } }")
        #expect(rejected.status != 0)
        #expect(rejected.output.contains("`value` stores a reference type"), "\\(rejected.output)")
    }

    @Test("@TLAName on a model rejects a dynamic module name")
    func modelWithDynamicFormalModuleNameDoesNotTypeCheck() throws {
        let build = try buildExternalConsumer("InvalidDynamicModelName")

        #expect(build.status != 0)
        #expect(build.output.contains("Give the model one TLA+ module name with one `@TLAName(\"Name\")`"))
    }

    @Test("A leftover module name argument is a compile error that shows @TLAName")
    func modelNameArgumentDoesNotTypeCheck() throws {
        let build = try buildExternalConsumer("InvalidModelNameArgument")

        #expect(build.status != 0)
        #expect(build.output.contains("Write @TLAName(\"Name\") @TLAModel to give the module another TLA+ name."))
    }

    @Test("A leftover process name argument is a compile error that shows @TLAName")
    func processNameArgumentDoesNotTypeCheck() throws {
        let build = try buildExternalConsumer("InvalidProcessNameArgument")

        #expect(build.status != 0)
        #expect(build.output.contains("Write @TLAName(\"Name\") @Process to give the process another TLA+ name."))
    }

    @Test("@TLAModel rejects class and actor declarations")
    func modelMacroRejectsReferenceAndActorHosts() throws {
        for fixture in ["InvalidModelClassHost", "InvalidModelActorHost"] {
            let build = try buildExternalConsumer(fixture)

            #expect(build.status != 0)
            #expect(build.output.contains("@TLAModel requires a struct."))
        }
    }

    @Test("@TLAModel rejects observer-backed instance state")
    func modelWithObservedInstanceStateDoesNotTypeCheck() throws {
        let build = try buildExternalConsumer("InvalidObservedModelState")

        #expect(build.status != 0)
        #expect(build.output.contains("A model property has no observers."))
    }

    @Test("External clients compile against generated typed application surfaces")
    func generatedTypedSurfaceCompilesExternally() throws {
        let execution = try runExternalConsumer("GeneratedTypedSurface")

        #expect(execution.status == 0, Comment(rawValue: execution.output))
    }

    @Test("A client cannot replace the snapshot, advance control, or reach inside the actor")
    func generatedStorageIsPrivate() throws {
        let build = try buildExternalConsumer("InvalidGeneratedStorageAccess")

        #expect(build.status != 0)
        #expect(build.output.contains("'snapshot' is a get-only property"))
        #expect(build.output.contains("'position' is a get-only property"))
        #expect(build.output.contains("'machine' is inaccessible due to 'private' protection level"))
    }

    private func requireSendable<Value: Sendable>(_: Value.Type) {}
}
