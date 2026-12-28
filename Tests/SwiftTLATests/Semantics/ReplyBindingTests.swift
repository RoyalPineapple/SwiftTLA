@testable import SwiftTLA
@testable import CheckFixtures
import Testing

struct ReplyBindingTests {
    @Test("An ordinary turn cannot discharge a silent service reply at the same site")
    func occurrence() throws {
        typealias Machine = ServicePoll.Machine
        let waiting = try Machine.makeMachine()
        let edges = try waiting.successors()
        #expect(edges.count == 2)
        let silent = try #require(edges.first { $0.machine.snapshot == waiting.snapshot })
        let ready = try #require(edges.first { $0.machine.snapshot != waiting.snapshot })
        let obligations = try waiting.fairnessConditions()
        #expect(obligations.count == 2)
        let reply = try #require(obligations.first { $0.matches(silent.action) })
        #expect(!reply.isStrong)
        for edge in edges {
            #expect(try Machine.takesFairMove(reply, action: edge.action, from: waiting.snapshot, to: edge.machine.snapshot))
        }
        let mark = try #require(try ready.machine.successors().first)
        #expect(!reply.matches(mark.action))
        let process = try #require(obligations.first { $0.matches(mark.action) })
        #expect(!process.matches(silent.action))
        #expect(try !Machine.takesFairMove(process, action: mark.action, from: ready.machine.snapshot, to: ready.machine.snapshot))
    }

    @Test("Two pending calls to one method have independent weak obligations")
    func sites() throws {
        let start = try IndependentReplies.Machine.makeMachine()
        let steps = try start.successors()
        #expect(steps.count == 2)
        let obligations = try start.fairnessConditions()
        #expect(obligations.count == 3)
        for step in steps {
            let matching = obligations.indices.filter { obligations[$0].matches(step.action) }
            #expect(matching.count == 1)
            let index = try #require(matching.first)
            let reply = obligations[index]
            #expect(!reply.isStrong)
            #expect(steps.filter { reply.matches($0.action) }.count == 1)
            #expect(try IndependentReplies.Machine.takesFairMove(reply, action: step.action,
                from: start.snapshot, to: step.machine.snapshot))
        }
        let after = try #require(steps.first { $0.machine.snapshot != start.snapshot })
        let consumed = try #require(obligations.first { $0.matches(after.action) })
        #expect(try after.machine.successors().allSatisfy { !consumed.matches($0.action) })
    }

    @Test("A modeled error and both Bool results consume the same reply")
    func errors() throws {
        let start = try ThrowingPoll.Machine.makeMachine()
        let steps = try start.successors()
        #expect(steps.count == 3)
        let silent = try #require(steps.first { $0.machine.snapshot == start.snapshot })
        let promises = try start.fairnessConditions().filter { $0.matches(silent.action) }
        #expect(promises.count == 1)
        let reply = try #require(promises.first)
        for step in steps {
            #expect(try ThrowingPoll.Machine.takesFairMove(reply, action: step.action,
                from: start.snapshot, to: step.machine.snapshot))
        }
    }

    @Test("A blocked step enables no reply, and an unpromised timer creates no obligation")
    func blocked() throws {
        let lock = try ServiceLock.Machine.makeMachine()
        let obligations = try lock.fairnessConditions()
        #expect(obligations.count == 2)
        let inputs = try lock.successors()
        #expect(inputs.count == 1)
        let input = try #require(inputs.first)
        #expect(obligations.allSatisfy { !$0.matches(input.action) })
        #expect(input.action == .unlock)
        let opened = try #require(try input.machine.successors().first)
        let timer = try #require(try opened.machine.successors().first)
        let promise = try #require(obligations.first { $0.matches(timer.action) })
        #expect(!promise.matches(opened.action))

        let unpromised = try UnpromisedLock.Machine.makeMachine()
        let unlock = try #require(try unpromised.successors().first { $0.action == .unlock })
        let ready = try #require(try unlock.machine.successors().first)
        let answer = try #require(try ready.machine.successors().first)
        let ordinary = try unpromised.fairnessConditions()
        #expect(ordinary.count == 1)
        #expect(ordinary.allSatisfy { $0.matches(ready.action) && !$0.matches(answer.action) })
    }
}
