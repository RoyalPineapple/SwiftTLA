import SwiftTLATesting
import Testing

private func show(_ name: String, _ report: CheckReport) {
    print("BEGIN \(name)\n" + report.description + "\nEND \(name)")
}

@Test func chapterOneSmall() async throws {
    show("first", try await #check(Deli.self, claims: \.signNeverGoesBack))
    show("weak", try await #check(SkippingDeli.self, claims: \.signNeverGoesBack))
    show("oldOnPayMoves", try await #check(PayMovesSignDeli.self, claims: \.neverSkipsATicket))
    show("newOnPayMoves", try await #check(PayMovesSignDeli.self, claims: \.oneTicketAtATime, failing: \.oneTicketAtATime))
    show("broken", try await #check(SkippingDeli.self, claims: \.oneTicketAtATime, failing: \.oneTicketAtATime))
    show("repaired", try await #check(Deli.self, claims: \.oneTicketAtATime))
    show("fixed", try await #check(Deli.self, claims: \.oneTicketAtATime, \.everyoneCanGetASandwich))
    show("empty", try await #check(Deli.self, claims: \.lineEmpties, failing: \.lineEmpties))
    show("staffed", try await #check(StaffedDeli.self))
}

@Test func customer151() async throws {
    show("oversold", try await #check(SoldOutDeli.self, claims: \.enoughSandwiches, failing: \.enoughSandwiches))
}

@Test func chapterOneEndless() async throws {
    try await withKnownIssue {
        let report = try await #check(EndlessDeli.self)
        #expect(report.outcome == .stateLimitReached)
        show("endless", report)
    } matching: { issue in
        issue.comments.contains { $0.rawValue.contains("EndlessDeli did not finish: the search reached its limit of 1000000 states") }
    }
}

@Test func chapterOneRuntime() throws {
    var deli = try Deli(configuredWith: .init())
    do {
        try deli.send(.serve)
        Issue.record("Served an empty line")
    } catch { print("BEGIN refusal\n\(error)\nEND refusal") }
    #expect(try deli.send(.order) == [.ticket(number: 1)])
    #expect(try deli.send(.order) == [.ticket(number: 2)])
    #expect(try deli.send(.serve) == [.sandwich(ticket: 1)])
    var staffed = try StaffedDeli(configuredWith: .init())
    #expect(try staffed.send(.order) == [.ticket(number: 1), .sandwich(ticket: 1)])
    #expect(try staffed.send(.order) == [.ticket(number: 2), .sandwich(ticket: 2)])
}

@Test func quietShift() async throws {
    show("quiet", try await #check(QuietDeli.self, failing: \.staffGoHome))
}
