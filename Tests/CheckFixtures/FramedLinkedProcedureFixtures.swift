import SwiftTLA
import SwiftTLAMacros

@TLAModel struct ProcedureMeasurementService {
    private(set) var consumed = 0

    @Action mutating func measure(@In(2...4) sample: Int) -> Int {
        consumed += sample
        return sample * 2
    }
}

@TLAModel struct FramedProcedureClient {
    @Linked var endpoint: ProcedureMeasurementService
    private(set) var value = 0
    private(set) var finished = false

    @Process private static func run() async throws {
        try await begin()
        try await measure()
        try await finish()
    }

    @Step private mutating func begin() { value = 1 }

    @TLAName("Measure") private mutating func measure() async throws {
        let answer = try await endpoint.measure(sample: 3)
        value = answer
    }

    @Step private mutating func finish() { finished = true }
}

@TLAModel struct FramedProcedureOwner {
    @Linked var device = ProcedureMeasurementService()
    @Owned private(set) var client = FramedProcedureClient(endpoint: \Self.$device)

    @Invariant var consistent: Bool { !client.finished || client.value == 6 }
    @Reachable var complete: Bool { client.finished && client.value == 6 }
}
