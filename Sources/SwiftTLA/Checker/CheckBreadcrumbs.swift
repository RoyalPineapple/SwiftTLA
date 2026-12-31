import Foundation

/// A checker child can leave one current site for the test process. Other searches have no recorder.
package enum CheckBreadcrumbs {
    @TaskLocal package static var current: (any CheckSiteRecorder)?
}

package protocol CheckSiteRecorder: Sendable {
    /// Retire the last source before a new search can evaluate any of its own claims.
    func beginSearch(retaining: Bool) -> URL?
    func startingInitial()
    func startingChoice(_ selected: Int, of count: Int)

    /// The zero-based source in this search's retained columns.
    func source(_ id: Int)
    func site(_ phase: String)
    /// Keep the arrival's predecessor while identifying its selected getter.
    func invariant(_ name: String, at location: AuthoredBranchLocation?)
    func action(_ value: (any Sendable)?, at source: Int)
    /// All alternatives of this binding have returned. The next domain can trap before another attempt.
    func finishedAction(on machine: Any.Type)
    func fairness(_ names: [String])
    func temporal(_ property: any Sendable, at id: Int?)
}

extension StateMachine {
    /// Publish at the selection guard. A trap cannot return a property to the caller
    /// and replaying the getter to identify it would execute the fault again.
    @_documentation(visibility: internal)
    public static func _checksInvariant(_ property: Property, named name: String, in selection: Set<Property>) -> Bool {
        guard selection.contains(property) else { return false }
        CheckBreadcrumbs.current?.invariant(name, at: authoredInvariantLocations[property])
        return true
    }
}
