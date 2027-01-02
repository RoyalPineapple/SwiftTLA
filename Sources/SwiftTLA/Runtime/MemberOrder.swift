#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Whether a model's `contains(where:)` and `allSatisfy` over a `Set` or a dictionary test every member.
///
/// Swift stops at the first member that decides the answer, in the collection's hash order, which changes from one
/// process to the next. TLA+ has no order there: the export asks every member's test to be defined. So a test that
/// can stop the program on one member must stop the check whatever the order. A check's own process tests every
/// member; a running app keeps Swift's early stop, which gives the same answer whenever every member's test is
/// defined, as the check has shown. The app may do less than the check, never more.
///
/// The choice is a constant of the process, read once. The checked copy of each claim would be the cleaner place for
/// it, but claims, their helpers and their closures have no checked copy yet, and the case that needs it (a claim over
/// a Set) is a claim.
package enum _MemberOrder {
    /// The environment variable a check's process sets before any model code runs.
    package static let variable = "SWIFTTLA_TESTS_EVERY_MEMBER"

    /// Read at the first test over an unordered collection, and fixed for the rest of the process.
    @usableFromInline package static let testsEveryMember: Bool = getenv(variable) != nil

    /// Called once by each entry point of a check's own process, before any model code runs. Stops the process if a
    /// model's test already ran with Swift's early stop, since the check would then not test every member.
    package static func testEveryMember() {
        setenv(variable, "1", 1)
        precondition(testsEveryMember, "A model test ran before the check started, so the check would stop early.")
    }
}
