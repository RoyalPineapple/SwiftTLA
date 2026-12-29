import Testing

/// A model is declared in one file and first used in another, inside a generic call.
struct CrossFileMachineConformanceTests {
    @Test("Only the declaring root can present a machine for checking")
    func checkingRequiresTheDeclaredOwner() throws {
        let models = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel struct Button {
            private(set) var down = false
            @Action mutating func press() { down = true }
        }
        @TLAModel struct Panel {
            @Owned private(set) var button = Button()
            @Action mutating func press() { button.press() }
        }
        """
        let use = """
        import SwiftTLA
        func accept<Root: CheckableModel>(_ root: Root.Type) -> Root.Subject.Type { Root.Subject.self }
        @main struct Client {
            static func main() {
                let _: Button.Type = accept(Button.self)
                let _: Panel.Subject.Type = accept(Panel.self)
            }
        }
        """
        let valid = try runExternalGeneratedConsumer(files: [("Models.swift", models), ("Use.swift", use)], run: false)
        try #require(valid.status == 0, "\(valid.output)")
        for name in ["Button", "Panel"] {
            let client = use + """

            struct Impostor: CheckableModel {
                typealias Subject = \(name).Subject
                static var _checkerSubject: Subject.Type { Subject.self }
||||||| parent of 057f31f09 (Require the bound reduction facts at #check and retire the separate authorization Boolean)
                typealias Machine = \(name).Machine
                static var _swiftTLAValueSymmetry: ValueSymmetryRecord? { \(name)._swiftTLAValueSymmetry }
            }
            """
            let invalid = try runExternalGeneratedConsumer(files: [("Models.swift", models), ("Use.swift", client)], run: false)
            #expect(invalid.status != 0, "accepted a borrowed \(name).Subject")
            #expect(invalid.output.contains("Impostor") && invalid.output.contains("CheckableModel")
                    && invalid.output.contains("SystemModel"), "\(invalid.output)")
        }
    }

    /// The state's conformances come from a macro. The machine's conformance must not depend on
    /// which file asks for them first.
    @Test("A machine conforms when its first use is a generic call in another file")
    func machineConformsWhenFirstUsedInsideAGenericCallInAnotherFile() throws {
        let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct CrossFileChoice {
            private(set) var value = 0

            @Action mutating func choose(@In(Set([1, 2])) branch: Int) throws {
                let selected = try #oneOf(1...3)
                value = selected
            }

            @Constraint var admitted: Bool { value <= 2 }
        }

        @TLAModel
        struct CrossFileConfiguredChoice {
            let limit: Int
            private(set) var value = 0

            @Action mutating func choose(@In(Set([1, 2])) branch: Int) throws {
                let selected = try #oneOf(1...3)
                value = selected
            }

            @Constraint var admitted: Bool { value <= limit }
        }
        """#
        let client = #"""
        import SwiftTLA

        func reachedValues() throws -> Set<Int> {
            let graph = try ReachabilityGraph(initialMachines: CrossFileChoice.initialMachines(), maximumStates: 4)
            let reached = Set(graph.transitions.keys.map(\.state.value))
            var pending = try CrossFileChoice.initialMachines()
            var seen: Set<CrossFileChoice.Identity> = []
            while let machine = pending.popLast() {
                guard seen.insert(machine.snapshot).inserted else { continue }
                pending.append(contentsOf: try machine.successors().filter { $0.machine.value <= 2 }.map(\.machine))
            }
            return seen.count == reached.count ? reached : []
        }

        func configuredReachedValues() throws -> Set<Int> {
            let initial = try CrossFileConfiguredChoice.initialMachines(configuration: .init(limit: 2))
            let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 4)
            let reached = Set(graph.transitions.keys.map(\.state.value))
            var pending = try CrossFileConfiguredChoice.initialMachines(configuration: .init(limit: 2))
            var seen: Set<CrossFileConfiguredChoice.Identity> = []
            while let machine = pending.popLast() {
                guard seen.insert(machine.snapshot).inserted else { continue }
                pending.append(contentsOf: try machine.successors().filter { $0.machine.value <= 2 }.map(\.machine))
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
