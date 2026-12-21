import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct WideBudgetService {
    let alternatives: Int
    let wrongReplyAt: Int
    private(set) var choice = 0

    @Action mutating func ask() throws -> Bool {
        try #when(choice == 0)
        let selected = try #oneOf(1...alternatives)
        choice = selected
        return choice != wrongReplyAt
    }

    @Invariant var validChoice: Bool { choice >= 0 && choice <= alternatives }
}

@Fair @TLAModel
struct WideBudgetClient {
    @Linked var service: WideBudgetService
    private(set) var accepted = false
    private(set) var finished = false

    @Process private mutating func request() async throws {
        accepted = try await service.ask()
        finished = true
    }
}

@TLAModel
struct WideBudgetOwner {
    let alternatives: Int
    let wrongReplyAt: Int
    @Linked var service: WideBudgetService
    @Owned private(set) var client = WideBudgetClient(service: \Self.$service)

    init(alternatives: Int, wrongReplyAt: Int) {
        self.alternatives = alternatives
        self.wrongReplyAt = wrongReplyAt
        service = WideBudgetService(alternatives: alternatives, wrongReplyAt: wrongReplyAt)
    }

    @Invariant var successfulIfFinished: Bool { !client.finished || client.accepted }
    @Reachable var completed: Bool { client.finished }
}

/// Both states admit the whole finite input domain and produce the same result
/// for each sample. Two states with 600 inputs yield 1,200 distinct edges.
@TLAModel
struct DenseBudgetService {
    private(set) var phase = 0

    @Action mutating func inspect(@In(1...600) sample: Int) -> Int {
        phase = 1 - phase
        return sample % 2
    }

    @Invariant var validPhase: Bool { phase == 0 || phase == 1 }
}

@Fair @TLAModel
struct DenseBudgetClient {
    @Linked var service: DenseBudgetService
    private(set) var answer = -1
    private(set) var finished = false

    @Process private mutating func request() async throws {
        answer = try await service.inspect(sample: 600)
        finished = true
    }
}

@TLAModel
struct DenseBudgetOwner {
    @Linked var service = DenseBudgetService()
    @Owned private(set) var client = DenseBudgetClient(service: \Self.$service)

    @Invariant var evenAnswer: Bool { !client.finished || client.answer == 0 }
    @Reachable var completed: Bool { client.finished }
}
