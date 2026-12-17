#if compiler(>=6.2)
extension StateMachine {
    /// Runs one native check on the generic executor in the caller's task.
    @_spi(NativeCheckConcurrency)
    @concurrent public func checkReportAsync(
        properties: Set<Property>, checkDeadlock: Bool, maximumStates: Int,
        stateComparison: NativeStateComparison? = nil
    ) async throws -> CheckReport<Self> {
        try Task.checkCancellation()
        let report = try checkReport(properties: properties, checkDeadlock: checkDeadlock, maximumStates: maximumStates,
                                     stateComparison: stateComparison)
        try Task.checkCancellation()
        return report
    }
}
#endif
