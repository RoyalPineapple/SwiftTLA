import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct LibraryTargetTests {
    @Test func aLocalReceiverHidesOnlyTheCallsInItsScope() throws {
        let source = """
            @TLALibrary enum Bucket {
                static func contains(_ n: Int) -> Bool { n == 7 }
            }
            @TLAModel struct Number {
                private(set) var value = 0
                func stored(_ Bucket: Set<Int>) -> Bool { Bucket.contains(value) }
                @Action mutating func test() throws {
                    let Bucket: Set<Int> = [0]
                    try #when(Bucket.contains(value))
                    value = 7
                }
                @Invariant var realCall: Bool { Bucket.contains(value) }
            }
            """
        let output = try GateTests.model(source).exported().tla
        #expect(output.contains("realCall == Bucket_contains(value)"))
        #expect(output.contains("value \\in Bucket"))
        #expect(output.components(separatedBy: "Bucket_contains(").count == 3)
    }

    @Test(arguments: ["WF_Math", "SF_Math"])
    func escapesOnlySynthesizedLibraryNames(_ name: String) throws {
        let source = """
            @TLALibrary enum \(name) {
                static func twice(_ n: Int) -> Int { n * 2 }
            }
            @TLAModel struct Number {
                private(set) var value = 1
                @Invariant var doubled: Bool { \(name).twice(value) == 2 }
            }
            """
        let output = try GateTests.model(source).exported()
        #expect(output.tla.contains("_\(name)_twice(n) == n * 2"))
        #expect(output.tla.contains("doubled == _\(name)_twice(value) = 2"))
        let explicit = source.replacingOccurrences(of: "static func", with: "@TLAName(\"\(name)_twice\") static func")
        let requested = try GateTests.model(explicit)
        #expect(throws: ExportDefect.self) { try requested.exported() }
    }

    @Test func anUnusedDeepHelperCannotHideALaterDeclarationOrBrokenSource() throws {
        let nested = String(repeating: "(", count: 24) + "0" + String(repeating: ")", count: 24)
        let library = """
            @TLALibrary enum Math {
                private static func padding() -> Int { \(nested) }
                static func twice(_ n: Int) -> Int { n * 2 }
            }
            """
        let source = """
            import Operations
            @TLAModel struct Number {
                private(set) var value = 1
                @Invariant var doubled: Bool { Math.twice(value) == 2 }
            }
            """
        func check(_ input: String) -> Gate.Result {
            Gate.check(sources: [("Model.swift", source)], libraries: ["Operations": [("Library.swift", input)]])
        }
        let result = check(library)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(model.helpers.map(\.name.swift) == ["Math.twice"])
        let incomplete = check(library + "\nlet truncated =")
        #expect(incomplete.models.isEmpty)
        #expect(!incomplete.diagnostics.isEmpty)
    }

    @Test func aDirectLibraryDependencySuppliesItsAuthoredMethods() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Demo/Models/Sources")
        func source(_ name: String) throws -> (file: String, source: String) {
            let path = root.appendingPathComponent(name)
            return (path.path, try String(contentsOf: path, encoding: .utf8))
        }
        let pair = try source("AccessoryReset/AccessoryResetPair.swift")
        let policy = try source("AccessoryPolicy/ResetPolicy.swift")
        let result = Gate.check(sources: [pair], libraries: ["AccessoryPolicy": [policy]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(model.name.swift == "AccessoryResetPair")
        let exported = try model.exported()
        #expect(exported.tla.contains("ResetPolicy_accepts"))
        // The hub's answer to the accessory's request is part of the connect step: a hub without power keeps it.
        #expect(exported.tla.contains("connect ==\n    /\\ ~accessory.connected\n"))
        #expect(exported.tla.contains("linkWaiting"))
        #expect(exported.configuration.contains("INVARIANT installedNoticeKeepsAccessorySafe"))
        let missing = Gate.check(sources: [pair])
        #expect(missing.diagnostics.first?.message.contains("AccessoryPolicy") == true)
        let other = ("Other.swift", "extension Int { func always() -> Bool { true } }")
        let untrusted = Gate.check(sources: [pair], libraries: ["AccessoryPolicy": [policy, other]])
        #expect(untrusted.diagnostics.first?.message.contains("AccessoryPolicy") == true)
    }
}

extension LibraryTargetTests {
    @Test func aSharedEnumSuppliesValuesAndCannotSupplyMethods() throws {
        let input = """
            import Palette
            @TLAModel struct Light {
                private(set) var color: Color = .red
                @Action mutating func go() { color = .green }
            }
            """
        let colors = #"@TLAShared enum Color: String, CaseIterable { case red = "R", green = "G" }"#
        func read(_ library: String) -> Gate.Result {
            Gate.check(sources: [("Light.swift", input)], libraries: ["Palette": [("Color.swift", library)]])
        }
        let result = read(colors)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains(#""R""#))
        #expect(tla.contains(#""G""#))

        for extra in [
            "@TLAShared enum Other { case blue; static func change() -> Int { 42 } }",
            "enum Other { case blue }",
            "extension Int { func always() -> Bool { true } }"
        ] {
            let refused = read(colors + "\n" + extra)
            #expect(refused.models.isEmpty)
            #expect(refused.diagnostics.contains { $0.message.contains("Palette") })
        }
    }
}

extension LibraryTargetTests {
    @Test func aSharedRecordResolvesItsFieldsInItsOwnModule() throws {
        let input = """
            import Palette
            @TLAModel struct Light {
                enum Color: String { case red = "local" }
                private(set) var pair: Pair = Pair(first: .red, second: .green)
                @Action mutating func swap() { pair = Pair(first: pair.second, second: pair.first) }
            }
            """
        let pair = "@TLAShared struct Pair { let first: Color; let second: Color }"
        let colors = #"@TLAShared enum Color: String { case red = "R", green = "G" }"#
        func read(_ library: String) -> Gate.Result {
            Gate.check(sources: [("Light.swift", input)], libraries: ["Palette": [("Pair.swift", pair), ("Color.swift", library)]])
        }
        let result = read(colors)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains(#"pair = [first |-> "R", second |-> "G"]"#))
        #expect(tla.contains("pair' = [first |-> pair.second, second |-> pair.first]"))
        #expect(read("").models.isEmpty)
        for extra in [
            "struct Other { let value: Int }",
            "@TLAShared struct Other { let value: Int; func change() -> Int { 42 } }",
            "@TLAShared struct Other { @Wrapped var value: Int }",
            "@TLAShared struct Other { let value: Missing }",
            "@TLAShared final class Other { let value = 0 }",
            "@TLAShared struct Other { let value: AnyObject }",
            "@TLAShared struct Other { let next: [Other] }",
            "@TLAShared struct Int { let value: Bool }"
        ] {
            let refused = read(colors + "\n" + extra)
            #expect(refused.models.isEmpty)
            #expect(refused.diagnostics.contains { $0.message.contains("Palette") })
        }
    }

    @Test func anUnqualifiedSharedTypeMustComeFromOnlyOneModule() {
        let input = """
            import A
            import B
            @TLAModel struct Holder {
                private(set) var value: Entry = Entry(number: 0)
                @Action mutating func clear() { value = Entry(number: 0) }
            }
            """
        let entry = "@TLAShared struct Entry { let number: Int }"
        let result = Gate.check(sources: [("Holder.swift", input)], libraries: [
            "A": [("A.swift", entry)], "B": [("B.swift", entry)]
        ])
        #expect(result.models.isEmpty)
        #expect(result.importedModels.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("Entry") })
    }
}

extension LibraryTargetTests {
    @Test func nativeLeafDependenciesFollowBoundUses() throws {
        let input = """
            import Palette
            import Operations
            @TLAModel struct Number {
                private(set) var value = 1
                @Action mutating func next() { value = Math.twice(value) }
            }
            @TLAModel struct Lamp {
                private(set) var color: Color = .red
                @Process private static func run() async throws { try await go() }
                @Step private mutating func go() { color = .green }
            }
            @TLAModel struct Local {
                enum Color: String { case red = "local" }
                private(set) var color: Color = .red
                @Action mutating func reset() { color = .red }
            }
            @TLAModel struct Unrelated {
                private(set) var value = 1
                @Action mutating func reset() { value = 0 }
            }
            """
        let palette = #"@TLAShared enum Color: String { case red = "R", green = "G" }"#
        let math = "@TLALibrary enum Math { static func twice(_ n: Int) -> Int { n * 2 } }"
        let result = Gate.check(sources: [("Models.swift", input)], libraries: [
            "Palette": [("Color.swift", palette)], "Operations": [("Math.swift", math)]
        ])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["Number", "Lamp", "Local", "Unrelated"])
        let leaves = result.importedModels
        try #require(leaves.map(\.record.name) == ["Number", "Lamp"])
        #expect(leaves.map(\.modules) == [["Operations"], ["Palette"]])
        #expect(leaves[0].owner.authoredInputs?.map(\.name.swift) == ["next"])
        #expect(leaves[0].owner.model?.helpers.map(\.name.swift) == ["Math.twice"])
        #expect(leaves[1].owner.processes.count == 1)
    }
}

extension LibraryTargetTests {
    @Test("A nested member's own calls and the holder's generated observations stay lexical")
    func holderLocalNames() throws {
        let process = """
            @Process private static func run() async throws { try await clear() }
            @Step private mutating func clear() { on = false }
            """
        for (role, steps, body, claim) in [
            ("@Owned private(set)", process, "lamp.press()", "@Invariant var changed: Bool { previous.lamp.on != lamp.on }"),
            ("@Linked", "", "try $lamp.send(.press)", "@Invariant var empty: Bool { pendingDeliveries.isEmpty }"),
            ("@Owned private(set)", "", "lamp.press()", "@Constraint var admitted: Bool { isEnabled(.action(.push)) }")
        ] {
            let source = """
                @TLAModel struct Panel {
                    @TLAModel struct Lamp {
                        private(set) var on = false
                        @Action mutating func press() { on = true }
                        \(steps)
                    }
                    \(role) var lamp = Lamp()
                    @Action mutating func push() throws { \(body) }
                    \(claim)
                }
                """
            let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
            let checked = Gate.check(sources: [("Panel.swift", source)])
            try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
            #expect(checked.models.contains { $0.name.swift == "Panel" })
            #expect(checked.importedModels.isEmpty)
            #expect(!Gate.check(declaration: model).needsTargetNames)
        }
    }

    @Test("Missing owned members cannot hide target-bound handler calls or member arguments")
    func holderBindingAgreement() throws {
        let child = """
            @TLAModel struct Worker {
                @Outputs enum Output: Hashable, Sendable { case done }
                private(set) var value = 0
                @Action mutating func set(@In(0...1) _ n: Int) { value = n; outputs.done() }
            }
            """
        let dependencies = """
            @TLALibrary enum Math { static func twice(_ n: Int) -> Int { n * 2 } }
            @TLAShared struct Quantity { let number: Int }
            @TLAShared enum Palette: String { case red = "R" }
            """
        for (argument, assignment, needsBinding) in [
            ("1", "Math.twice(1)", true),
            ("Quantity(number: 1).number", "1", true),
            ("Palette.red == Palette.red ? 1 : 0", "1", true),
            // Read alone, the holder cannot construct a member declared in another file either.
            ("1", "1", true)
        ] {
            let holder = """
                @TLAModel struct Holder {
                    @Owned private(set) var worker = Worker()
                    private(set) var received = 0
                    @Action mutating func send() { worker.set(\(argument)) }
                    @Outputs(of: \\Self.worker)
                    private mutating func handle(_ output: Worker.Output) {
                        switch output { case .done: received = \(assignment) }
                    }
                }
                """
            let model = try #require(Parser.parse(source: holder).statements.first?.item.as(StructDeclSyntax.self))
            let attached = Gate.check(declaration: model)
            #expect(attached.diagnostics.isEmpty)
            #expect(attached.needsTargetNames == needsBinding)
            let result = Gate.check(sources: [("Holder.swift", holder), ("Worker.swift", child), ("Helpers.swift", dependencies)],
                attachedImports: [])
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            let targets = result.importedModels.filter { $0.record.name == "Holder" }
            #expect(targets.count == (needsBinding ? 1 : 0))
            #expect(targets.count == (attached.needsTargetNames ? 1 : 0))
        }
    }
}
