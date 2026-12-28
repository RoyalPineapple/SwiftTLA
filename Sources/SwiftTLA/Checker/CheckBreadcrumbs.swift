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
    func action(_ value: (any Sendable)?, at source: Int)
    func fairness(_ names: [String])
    func temporal(_ property: any Sendable, at id: Int?)
}
