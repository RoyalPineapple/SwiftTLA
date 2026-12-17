import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The combining pass turns two parsed models and their wires into one ordinary model.
struct PairedMachineCombinationTests {
    private typealias Fixture = PairedMachineFixture
    private let askerQueue = Fixture.askerQueue
    private let helperQueue = Fixture.helperQueue

    private func step(_ name: String, in model: TLASpec) throws -> AtomicStep {
        try #require(model.sourceAtomicSteps.first { $0.model.label.name == name })
    }

    private func diagnostic(_ pair: PairedMachines) -> CompilationDiagnostic? {
        do {
            _ = try pair.combined()
            return nil
        } catch let diagnostic as CompilationDiagnostic {
            return diagnostic
        } catch {
            return nil
        }
    }

    @Test("the combined model has both sets of variables under role names, and one hidden queue for each direction")
    func variablesAndQueues() throws {
        let combined = try Fixture.pair(wires: Fixture.bothWires).combined()

        #expect(combined.variables.map(\.name) == ["askerPending", "askerAnswers", "helperServed", askerQueue, helperQueue])
        #expect(combined.variables.map(\.origin) == [.source, .source, .source, .compiler, .compiler])
        #expect(combined.variables.map(\.displayLabel) == ["asker.pending", "asker.answers", "helper.served", nil, nil])
        #expect(combined.variables.suffix(2).map(\.tlaName) == ["askerOutbox", "helperOutbox"])
        #expect(combined.variables.suffix(2).map(\.initialization) == [
            .expression(TransitionEffectOperand.empty), .expression(TransitionEffectOperand.empty)
        ])
        #expect(combined.variables.prefix(3).map(\.initialization) == [.value(.bool(false)), .value(.int(0)), .value(.int(0))])
        #expect(combined.observesTransitionEffects)
        #expect(combined.actions.isEmpty)
    }

    @Test("every step of each machine is kept, then one delivery step for each wire")
    func stepOrder() throws {
        let combined = try Fixture.pair(wires: Fixture.bothWires).combined()

        #expect(combined.sourceAtomicSteps.map(\.model.label.name) == [
            "asker_ask", "asker_answered", "helper_serve", "deliver_asker_request", "deliver_helper_reply"
        ])
    }

    @Test("a wired request joins the sender's queue, an unwired request stays an effect marked with its role, and the step waits for room")
    func senderStep() throws {
        let combined = try Fixture.pair(wires: Fixture.bothWires).combined()

        #expect(try step("asker_ask", in: combined).model.statements == [
            .letBinding(variable: .local("__queueStart"), value: Fixture.length(askerQueue), [
                .when(.not(.variable("askerPending"))),
                .set(target: .root("askerPending"), value: .bool(true)),
                Fixture.queued("request()", in: askerQueue),
                Fixture.effect("asker.log()"),
                Fixture.fits(askerQueue)
            ])
        ])
        // A step that sends nothing does not wait.
        #expect(try step("asker_answered", in: combined).model.statements == [
            .when(.variable("askerPending")),
            .set(target: .root("askerPending"), value: .bool(false)),
            .set(target: .root("askerAnswers"), value: .add(.variable("askerAnswers"), .int(1)))
        ])
    }

    @Test("a delivery takes the front message and runs the receiver's step, whose reply joins the opposite queue")
    func deliveryStep() throws {
        let combined = try Fixture.pair(wires: Fixture.bothWires).combined()
        let accepts = StateExpr.lessThan(.variable("helperServed"), .int(2))

        let delivery = try step("deliver_asker_request", in: combined)
        #expect(delivery.bindings.isEmpty)
        #expect(delivery.model.statements == [
            .when(.ifThenElse(Fixture.isFront(askerQueue, "request()"), accepts, .bool(false))),
            .set(target: .root(askerQueue), value: .tupleTail(.variable(askerQueue))),
            .letBinding(variable: .local("__queueStart"), value: Fixture.length(helperQueue), [
                .when(accepts),
                .set(target: .root("helperServed"), value: .add(.variable("helperServed"), .int(1))),
                Fixture.queued("reply()", in: helperQueue),
                Fixture.fits(helperQueue)
            ])
        ])
        // The receiver of `reply()` sends nothing, so its delivery does not wait on a queue.
        #expect(try step("deliver_helper_reply", in: combined).model.statements == [
            .when(.ifThenElse(Fixture.isFront(helperQueue, "reply()"), .variable("askerPending"), .bool(false))),
            .set(target: .root(helperQueue), value: .tupleTail(.variable(helperQueue))),
            .when(.variable("askerPending")),
            .set(target: .root("askerPending"), value: .bool(false)),
            .set(target: .root("askerAnswers"), value: .add(.variable("askerAnswers"), .int(1)))
        ])
    }

    @Test("each delivery step is weakly fair, and nothing else is")
    func deliveryFairness() throws {
        let combined = try Fixture.pair(wires: Fixture.bothWires).combined()

        #expect(combined.fairness == [.weakFairness("deliver_asker_request"), .weakFairness("deliver_helper_reply")])
    }

    @Test("the two built-in checks are invariants of the combined model")
    func builtInChecks() throws {
        let combined = try Fixture.pair(wires: Fixture.bothWires, capacity: 3).combined()

        #expect(combined.invariants.map(\.name) == ["NoUnacceptedMessage", "NoQueueOverfill"])
        #expect(combined.invariants[0].body == .and(
            .ifThenElse(Fixture.isFront(askerQueue, "request()"), .lessThan(.variable("helperServed"), .int(2)), .bool(true)),
            .ifThenElse(Fixture.isFront(helperQueue, "reply()"), .variable("askerPending"), .bool(true))))
        #expect(combined.invariants[1].body == .and(
            .lessOrEqual(Fixture.length(askerQueue), .int(3)), .lessOrEqual(Fixture.length(helperQueue), .int(3))))
        // The same capacity bounds the wait of a sending step.
        guard case .letBinding(_, _, let body)? = try step("asker_ask", in: combined).model.statements.first else {
            Issue.record("Expected the sending step to record its queue's starting length")
            return
        }
        #expect(body.last == Fixture.fits(askerQueue, capacity: 3))
    }

    @Test("a wire that discards has a discard step, shares one fairness obligation with its delivery, and is not checked for acceptance")
    func discardingWire() throws {
        let combined = try Fixture.pair(wires: [
            .init(from: .first, effect: "request", action: "serve", unaccepted: .discard),
            .init(from: .second, effect: "reply", action: "answered")
        ]).combined()
        let accepts = StateExpr.lessThan(.variable("helperServed"), .int(2))

        #expect(combined.sourceAtomicSteps.map(\.model.label.name) == [
            "asker_ask", "asker_answered", "helper_serve",
            "deliver_asker_request", "discard_asker_request", "deliver_helper_reply"
        ])
        #expect(try step("discard_asker_request", in: combined).model.statements == [
            .when(.ifThenElse(Fixture.isFront(askerQueue, "request()"), .not(accepts), .bool(false))),
            .set(target: .root(askerQueue), value: .tupleTail(.variable(askerQueue)))
        ])
        #expect(combined.fairness == [
            .weakFairnessActionGroup(["deliver_asker_request", "discard_asker_request"]),
            .weakFairness("deliver_helper_reply")
        ])
        #expect(combined.invariants.first { $0.name == "NoUnacceptedMessage" }?.body
            == .ifThenElse(Fixture.isFront(helperQueue, "reply()"), .variable("askerPending"), .bool(true)))
    }

    @Test("each route names the message's signature, the receiver's step and the steps that deliver and discard it")
    func wireRoutes() throws {
        let routes = try Fixture.pair(wires: [
            .init(from: .first, effect: "request", action: "serve", unaccepted: .discard),
            .init(from: .second, effect: "reply", action: "answered")
        ]).routes()

        #expect(routes.map(\.sender) == [.first, .second])
        #expect(routes.map(\.signature) == ["request()", "reply()"])
        #expect(routes.map(\.receiverStep) == ["serve", "answered"])
        #expect(routes.map(\.deliveryStep) == ["deliver_asker_request", "deliver_helper_reply"])
        #expect(routes.map(\.discardStep) == ["discard_asker_request", nil])
    }

    @Test("without a failing wire there is no acceptance check, and an unwired effect of either machine stays an effect")
    func unwiredPair() throws {
        let combined = try Fixture.pair(wires: []).combined()

        #expect(combined.invariants.map(\.name) == ["NoQueueOverfill"])
        #expect(combined.fairness.isEmpty)
        #expect(combined.sourceAtomicSteps.map(\.model.label.name) == ["asker_ask", "asker_answered", "helper_serve"])
        #expect(try step("asker_ask", in: combined).model.statements == [
            .when(.not(.variable("askerPending"))),
            .set(target: .root("askerPending"), value: .bool(true)),
            Fixture.effect("asker.request()"),
            Fixture.effect("asker.log()")
        ])
        #expect(try step("helper_serve", in: combined).model.statements.last == Fixture.effect("helper.reply()"))
    }

    @Test("a payload is read from the waiting message, checked against the receiver's domain, and copied before the message leaves")
    func payloadDelivery() throws {
        let queue = "$swiftTLA.queue.counter"
        let pair = PairedMachines(name: "CountAndRecord", first: .init(role: "counter", model: Fixture.counter),
            second: .init(role: "recorder", model: Fixture.recorder),
            wires: [.init(from: .first, effect: "note", action: "record")])
        let combined = try pair.combined()
        func integer(of message: StateExpr) -> StateExpr {
            // The first argument's integer lane: message[2][1][2].
            .tupleAccess(.tupleDynamicAccess(.tupleAccess(message, 2), .int(1)), 2)
        }
        let domain = StateExpr.setLiteral([.value(.int(0)), .value(.int(1))])

        let delivery = try step("deliver_counter_note", in: combined)
        #expect(delivery.bindings.isEmpty)
        #expect(delivery.model.statements == [
            .when(.ifThenElse(Fixture.isFront(queue, "note(count:)"),
                .in(integer(of: .tupleHead(.variable(queue))), domain), .bool(false))),
            .letBinding(variable: .local("__message"), value: .tupleHead(.variable(queue)), [
                .set(target: .root(queue), value: .tupleTail(.variable(queue))),
                .set(target: .root("recorderLast"), value: integer(of: .variable("__message")))
            ])
        ])
        // The receiver's own step keeps its argument: the outside world may still send the action.
        #expect(try step("recorder_record", in: combined).bindings.map(\.name) == ["value"])
    }

    @Test("the pair's own properties are kept, and each machine's properties are kept under its role")
    func properties() throws {
        var asker = Fixture.asker
        asker.invariants = [.init(name: "counted", body: .greaterOrEqual(.variable("answers"), .int(0)))]
        asker.reachabilityProperties = [.init(name: "waits", body: .variable("pending"))]
        asker.fairness = [.weakFairness("ask")]
        let quiet = PairedMachines(name: "AskAndServe", first: .init(role: "asker", model: asker),
            second: .init(role: "helper", model: Fixture.helper()), wires: Fixture.bothWires).isQuiet
        let pair = PairedMachines(name: "AskAndServe", first: .init(role: "asker", model: asker),
            second: .init(role: "helper", model: Fixture.helper()), wires: Fixture.bothWires,
            invariants: [.init(name: "QuietMeansAnswered", body: .or(.not(quiet), .not(.variable("askerPending"))))])
        let combined = try pair.combined()

        #expect(quiet == .and(.equal(Fixture.length(askerQueue), .int(0)), .equal(Fixture.length(helperQueue), .int(0))))
        #expect(combined.invariants.map(\.name) == ["asker_counted", "QuietMeansAnswered", "NoUnacceptedMessage", "NoQueueOverfill"])
        #expect(combined.invariants[0].body == .greaterOrEqual(.variable("askerAnswers"), .int(0)))
        #expect(combined.reachabilityProperties.map(\.name) == ["asker_waits"])
        #expect(combined.reachabilityProperties[0].body == .variable("askerPending"))
        #expect(combined.fairness.first == .weakFairness("asker_ask"))
    }

    @Test("combining the same input twice gives the same model")
    func deterministic() throws {
        let first = try Fixture.pair(wires: Fixture.bothWires).combined()
        let second = try Fixture.pair(wires: Fixture.bothWires).combined()

        #expect(first.variables == second.variables)
        #expect(first.sourceAtomicSteps.map(\.model.statements) == second.sourceAtomicSteps.map(\.model.statements))
        #expect(first.invariants == second.invariants)
        #expect(first.fairness == second.fairness)
    }

    @Test("a wire must name an effect that the sender issues")
    func unknownEffect() {
        let failure = diagnostic(Fixture.pair(wires: [.init(from: .first, effect: "shout", action: "serve")]))

        #expect(failure?.code == .unknownReference)
        #expect(failure?.path == "pair.wires.asker.shout")
        #expect(failure?.actual == #"no step issues 'shout'; issued effects: ["log()", "request()"]"#)
    }

    @Test("a wire must name an action that the receiver takes in a step")
    func unknownAction() {
        let failure = diagnostic(Fixture.pair(wires: [.init(from: .first, effect: "request", action: "sleep")]))

        #expect(failure?.code == .unknownReference)
        #expect(failure?.path == "pair.wires.asker.request")
        #expect(failure?.actual == #"no independent action named 'sleep'; actions: ["serve"]"#)
    }

    @Test("a wire must carry the payload its action takes")
    func payloadMismatch() {
        let missing = diagnostic(PairedMachines(name: "AskAndRecord", first: .init(role: "asker", model: Fixture.asker),
            second: .init(role: "recorder", model: Fixture.recorder),
            wires: [.init(from: .first, effect: "request", action: "record")]))
        let extra = diagnostic(PairedMachines(name: "CountAndServe", first: .init(role: "counter", model: Fixture.counter),
            second: .init(role: "helper", model: Fixture.helper()),
            wires: [.init(from: .first, effect: "note", action: "serve")]))

        #expect(missing?.code == .invalidAlgorithm)
        #expect(missing?.expected == "the payload of 'recorder.record': (Int)")
        #expect(missing?.actual == "the arguments of 'request()': ()")
        #expect(extra?.expected == "the payload of 'helper.serve': ()")
        #expect(extra?.actual == "the arguments of 'note(count:)': (Int)")
    }

    @Test("an effect has at most one wire, the roles differ, and a queue holds one message or more")
    func invalidPairShape() {
        let twice = diagnostic(Fixture.pair(wires: [
            .init(from: .first, effect: "request", action: "serve"),
            .init(from: .first, effect: "request()", action: "serve")
        ]))
        let sameRole = diagnostic(PairedMachines(name: "Twins", first: .init(role: "asker", model: Fixture.asker),
            second: .init(role: "asker", model: Fixture.helper()), wires: []))
        let empty = diagnostic(Fixture.pair(wires: Fixture.bothWires, capacity: 0))

        #expect(twice?.path == "pair.wires.request()")
        #expect(sameRole?.path == "pair.roles")
        #expect(empty?.path == "pair.capacity")
    }

    @Test("a wired action must state its whole condition in its guard, so that an unaccepted message can be told from a waiting one")
    func wiredActionWithLateWait() {
        var helper = Fixture.helper()
        helper.sourceAtomicSteps = [Fixture.step("serve", [
            .set(target: .root("served"), value: .add(.variable("served"), .int(1))),
            .when(.lessThan(.variable("served"), .int(2)))
        ])]
        let failure = diagnostic(PairedMachines(name: "AskAndServe", first: .init(role: "asker", model: Fixture.asker),
            second: .init(role: "helper", model: helper), wires: [.init(from: .first, effect: "request", action: "serve")]))

        #expect(failure?.code == .invalidAlgorithm)
        #expect(failure?.path == "pair.wires.request")
    }

    @Test("a member with a state constraint cannot join a pair")
    func unsupportedMember() {
        var asker = Fixture.asker
        asker.constraints = [.init(.bool(true))]
        let failure = diagnostic(PairedMachines(name: "AskAndServe", first: .init(role: "asker", model: asker),
            second: .init(role: "helper", model: Fixture.helper()), wires: []))

        #expect(failure?.path == "pair.first.asker")
        #expect(failure?.actual == "a state constraint")
    }

    @Test("the combined model compiles and renders through the unchanged pipeline")
    func compilesAsAnOrdinaryModel() throws {
        let combined = try Fixture.pair(wires: Fixture.bothWires).combined()

        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: combined.compile()))
        _ = try program.renderModule()

        #expect(program.behavior.actions.count == 5)
        // The two machines' variables, the two queues and the requested effects.
        #expect(program.layout.variables.count == 6)
    }
}
