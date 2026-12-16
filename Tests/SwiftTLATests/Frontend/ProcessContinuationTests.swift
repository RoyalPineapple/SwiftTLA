import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

@Suite("Process continuation lowering")
struct ProcessContinuationTests {
    @Test("Nested Boolean steps select existing labels and a false outer test stops")
    func nestedControl() throws {
        let source = """
        while await remaining() {
            await fetch()
            while await mismatch() {
                if await shouldShift() { await shift() }
                await follow()
            }
            await advance()
        }
        """
        let steps = try ProcessFlow.lower(body(source), processParameter: nil, steps: [
            "remaining": predicate("L3"), "fetch": unit("L5"), "mismatch": predicate("L6"),
            "shouldShift": predicate("L7"), "shift": unit("L8"), "follow": unit("L9"), "advance": unit("LVR")
        ])
        #expect(steps.map(\.label.name) == ["L3", "L5", "L6", "L7", "L8", "L9", "LVR"])
        #expect(steps.map(\.statements) == [
            [.ifElse(.variable("L3"), [jump("L5")], [.stop])],
            [jump("L6")],
            [.ifElse(.variable("L6"), [jump("L7")], [jump("LVR")])],
            [.ifElse(.variable("L7"), [jump("L8")], [jump("L9")])],
            [jump("L9")],
            [jump("L6")],
            [jump("L3")]
        ])
    }

    @Test("Pending retains its label, and only the completed or present result reaches its consumer")
    func forwarding() throws {
        let source = """
        while true {
            let maximum = await find(id)
            await choose(id, above: maximum)
            while let peer = await select(id) { await wait(id, peer: peer) }
            await release(id)
        }
        """
        let maximum = StateExpr.functionApply(.variable("maxima"), .currentProcess)
        let peer = StateExpr.functionApply(.variable("peers"), .currentProcess)
        let steps = try ProcessFlow.lower(body(source), processParameter: "id", steps: [
            "find": .init(label: .init(name: "Find"), parameterLabels: [nil], parameterTypes: [.int], kind: .progressValue,
                forwarded: .init(expression: maximum, type: .int)) { _, arguments, paths in
                #expect(arguments == [.currentProcess])
                return [.either(paths.pending, paths.completed)]
            },
            "choose": .init(label: .init(name: "Choose"), parameterLabels: [nil, "above"], parameterTypes: [.int, .int], kind: .unit,
                forwarded: nil) { _, arguments, paths in
                #expect(arguments == [.currentProcess, maximum])
                return paths.completed
            },
            "select": .init(label: .init(name: "Select"), parameterLabels: [nil], parameterTypes: [.int], kind: .optional,
                forwarded: .init(expression: peer, type: .int)) { _, _, paths in
                [.ifElse(.variable("foundPeer"), paths.onTrue, paths.onFalse)]
            },
            "wait": .init(label: .init(name: "Wait"), parameterLabels: [nil, "peer"], parameterTypes: [.int, .int], kind: .unit,
                forwarded: nil) { _, arguments, paths in
                #expect(arguments == [.currentProcess, peer])
                return paths.completed
            },
            "release": unit("Release", labels: [nil])
        ])
        #expect(steps.map(\.label.name) == ["Find", "Choose", "Select", "Wait", "Release"])
        #expect(steps.map(\.statements) == [
            [.either([jump("Find")], [jump("Choose")])], [jump("Select")],
            [.ifElse(.variable("foundPeer"), [jump("Wait")], [jump("Release")])],
            [jump("Select")], [jump("Find")]
        ])
    }

    @Test("A progress predicate's false result breaks only its inner loop",
        arguments: ["guard await wait(id, peer: peer) else { break }", "if await wait(id, peer: peer) {} else { break }"])
    func breaksInnerLoop(_ predicate: String) throws {
        let source = """
        while true {
            await outside(id)
            while let peer = await select(id) {
                \(predicate)
            }
            await enter(id)
        }
        """
        let peer = StateExpr.functionApply(.variable("peers"), .currentProcess)
        let steps = try ProcessFlow.lower(body(source), processParameter: "id", steps: [
            "outside": unit("Outside", labels: [nil]),
            "select": .init(label: .init(name: "Select"), parameterLabels: [nil], parameterTypes: [.int], kind: .optional,
                forwarded: .init(expression: peer, type: .int)) { _, _, paths in
                [.ifElse(.variable("hasPeer"), paths.onTrue, paths.onFalse)]
            },
            "wait": .init(label: .init(name: "Wait"), parameterLabels: [nil, "peer"], parameterTypes: [.int, .int], kind: .progressBoolean,
                forwarded: nil) { _, arguments, paths in
                #expect(arguments == [.currentProcess, peer])
                return [.either(paths.pending, [.ifElse(.variable("hasMorePeers"), paths.onTrue, paths.onFalse)])]
            },
            "enter": unit("Enter", labels: [nil])
        ])
        #expect(steps.map(\.label.name) == ["Outside", "Select", "Wait", "Enter"])
        #expect(steps.map(\.statements) == [
            [jump("Select")],
            [.ifElse(.variable("hasPeer"), [jump("Wait")], [jump("Enter")])],
            [.either([jump("Wait")], [.ifElse(.variable("hasMorePeers"), [jump("Select")], [jump("Enter")])])],
            [jump("Outside")]
        ])
    }

    @Test("A saved result cannot become a fresh state read after an intervening action")
    func rejectsExpiredResult() {
        let source = """
        let saved = await produce()
        await intervening()
        await consume(saved)
        """
        let steps: [String: ProcessFlow.Step] = [
            "produce": .init(label: .init(name: "Produce"), parameterLabels: [], parameterTypes: [], kind: .value,
                forwarded: .init(expression: .variable("storage"), type: .int)) { _, _, paths in paths.completed },
            "intervening": unit("Intervening"), "consume": unit("Consume", labels: [nil])
        ]
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body(source), processParameter: nil, steps: steps)
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Pass the stored result 'saved' to the next awaited step."))
                throw diagnostic
            }
        }
    }

    @Test("Neither a pending consumer nor a later occurrence can change the meaning of its label")
    func rejectsAmbiguousContinuation() {
        let source = """
        let saved = await produce()
        await consume(saved)
        """
        let producer = ProcessFlow.Step(label: .init(name: "Produce"), parameterLabels: [], parameterTypes: [], kind: .value,
            forwarded: .init(expression: .variable("storage"), type: .int)) { _, _, paths in paths.completed }
        let mutatingConsumer = ProcessFlow.Step(label: .init(name: "Consume"), parameterLabels: [nil], parameterTypes: [.int], kind: .progressUnit,
            forwarded: nil) { _, _, paths in
            [.either([.set(target: .root("storage"), value: .value(.int(0)))] + paths.pending, paths.completed)]
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body(source), processParameter: nil,
                    steps: ["produce": producer, "consume": mutatingConsumer])
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("cannot write 'storage'"))
                throw diagnostic
            }
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("await tick(); await tick()"), processParameter: nil,
                    steps: ["tick": unit("Tick")])
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("only one source site"))
                throw diagnostic
            }
        }
    }

    @Test("Calls bind the declared argument identity and type even when the turn ignores its argument")
    func rejectsWrongInput() {
        let produce = ProcessFlow.Step(label: .init(name: "Produce"), parameterLabels: [], parameterTypes: [], kind: .value,
            forwarded: .init(expression: .variable("storage"), type: .bool)) { _, _, paths in paths.completed }
        let steps = ["produce": produce, "consume": unit("Consume", labels: [nil])]
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("let saved = await produce(); await consume(saved)"), processParameter: nil, steps: steps)
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("has type Bool. This step expects Int."))
                throw diagnostic
            }
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("await consume(await produce())"), processParameter: nil, steps: steps)
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Bind the awaited result before passing it to another step."))
                throw diagnostic
            }
        }
    }

    @Test("Process identifiers cannot be supplied by another expression or shadowed by a result")
    func rejectsAnotherIdentity() {
        let producer = ProcessFlow.Step(label: .init(name: "Produce"), parameterLabels: [nil], parameterTypes: [.int], kind: .value,
            forwarded: .init(expression: .functionApply(.variable("storage"), .currentProcess), type: .int)) { _, _, paths in
            paths.completed
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("await run(other)"), processParameter: "id", steps: ["run": unit("Run", labels: [nil])])
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Pass the process identifier 'id' as the first step argument."))
                throw diagnostic
            }
        }
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try ProcessFlow.lower(body("let id = await produce(id)"), processParameter: "id", steps: ["produce": producer])
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("A process result cannot shadow its process identifier."))
                throw diagnostic
            }
        }
    }

    private func body(_ source: String) throws -> CodeBlockItemListSyntax {
        let file = Parser.parse(source: "func run() async {\n\(source)\n}")
        return try #require(file.statements.first?.item.as(FunctionDeclSyntax.self)?.body?.statements)
    }

    private func jump(_ label: String) -> AlgorithmStatementModel { .goto(.init(name: label)) }

    private func unit(_ label: String, labels: [String?] = []) -> ProcessFlow.Step {
        .init(label: .init(name: label), parameterLabels: labels, parameterTypes: labels.map { _ in .int },
            kind: .unit, forwarded: nil) { _, _, paths in paths.completed }
    }

    private func predicate(_ label: String) -> ProcessFlow.Step {
        .init(label: .init(name: label), parameterLabels: [], parameterTypes: [], kind: .boolean, forwarded: nil) { _, _, paths in
            [.ifElse(.variable(label), paths.onTrue, paths.onFalse)]
        }
    }
}
