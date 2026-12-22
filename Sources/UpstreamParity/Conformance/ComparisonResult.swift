/// Whether two runs agreed. A comparison report stores it, and `difference` says what differed.
package enum ComparisonResult: String, Codable, Sendable {
    case exact
    case different

    /// `exact` when nothing differed.
    package init(difference: String?) {
        self = difference == nil ? .exact : .different
    }
}
