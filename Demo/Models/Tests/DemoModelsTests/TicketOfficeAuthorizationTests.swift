import SwiftTLA
import TicketBooking
import XCTest

final class TicketOfficeAuthorizationTests: XCTestCase {
    private typealias Office = TicketOffice.PurchaseSession

    func testReplacedHoldRejectsBothOldAuthorizationResults() async throws {
        for approved in [true, false] {
            let office = try Office(configuration: .init(reserveFirst: true))
            do {
                try await office.purchase(for: 1) {
                    try await Self.replaceHold(on: office)
                    return approved
                }
                XCTFail("The old authorization used the replacement hold")
            } catch is CancellationError {}

            let replacement = await office.state
            XCTAssertEqual(replacement.pending, [1])
            XCTAssertTrue(replacement.booked.isEmpty)
            guard replacement.pending == [1], replacement.booked.isEmpty else { continue }
            try await office.send(.approve(buyer: 1))
            let booked = await office.state
            XCTAssertTrue(booked.pending.isEmpty)
            XCTAssertEqual(booked.booked, [1])
        }
    }

    func testAuthorizationErrorDoesNotReleaseAReplacementHold() async throws {
        let office = try Office(configuration: .init(reserveFirst: true))
        let unavailable = AuthorizationUnavailable()
        do {
            try await office.purchase(for: 1) {
                try await Self.replaceHold(on: office)
                throw unavailable
            }
            XCTFail("Expected the original authorization error")
        } catch let error as AuthorizationUnavailable {
            XCTAssertTrue(error === unavailable)
        }
        let replacement = await office.state
        XCTAssertEqual(replacement.pending, [1])
        XCTAssertTrue(replacement.booked.isEmpty)
    }

    func testReleasedHoldDoesNotMaskAuthorizationCancellation() async throws {
        let office = try Office(configuration: .init(reserveFirst: true))
        do {
            try await office.purchase(for: 1) {
                try await office.send(.decline(buyer: 1))
                throw CancellationError()
            }
            XCTFail("Expected the original authorization cancellation")
        } catch is CancellationError {}
        let released = await office.state
        XCTAssertTrue(released.pending.isEmpty)
        XCTAssertTrue(released.booked.isEmpty)
    }

    func testCancelledTaskDiscardsAnAuthorizationThatReturnsSuccess() async throws {
        let office = try Office(configuration: .init(reserveFirst: true))
        let payment = Task {
            try await office.purchase(for: 1) {
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            }
        }
        do {
            try await payment.value
            XCTFail("A cancelled payment must not book the seat")
        } catch is CancellationError {}
        let released = await office.state
        XCTAssertTrue(released.pending.isEmpty)
        XCTAssertTrue(released.booked.isEmpty)

        try await office.purchase(for: 2) { true }
        let booked = await office.state
        XCTAssertEqual(booked.booked, [2])
    }

    func testOtherBuyersAndRefusedActionsDoNotInvalidateTheAuthorization() async throws {
        let office = try Office(configuration: .init(reserveFirst: false))
        try await office.purchase(for: 1) {
            do {
                try await office.send(.begin(buyer: 1))
                XCTFail("The buyer still holds the original reservation")
            } catch GeneratedMachineError.noMatchingSuccessor {}
            try await office.purchase(for: 2) { false }
            return true
        }
        let booked = await office.state
        XCTAssertTrue(booked.pending.isEmpty)
        XCTAssertEqual(booked.booked, [1])
    }

    private static func replaceHold(on office: Office) async throws {
        let held = await office.state
        try await office.send(.decline(buyer: 1))
        try await office.send(.begin(buyer: 1))
        let replacement = await office.state
        XCTAssertEqual(replacement, held)
    }
}

private final class AuthorizationUnavailable: Error {}
