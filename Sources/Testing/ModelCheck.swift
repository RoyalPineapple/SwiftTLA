#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import SwiftTLA
import SwiftTLAPurity
import Testing

/// Checks every state the model can reach and returns everything the check found.
///
/// ```swift
/// @Test func holds() async throws {
///     let report = try await #check(TicketOffice.self, configuration: .init(reserveFirst: true))
///     #expect(report.outcome == .held)
/// }
///
/// let report = try await #check(TicketOffice.self, configuration: .init(reserveFirst: false), failing: \.oneSeat)
/// ```
///
/// After the model, supply any configuration and copy counts before `claims:`, `failing:`, `fairness:` and `maximumStates:`.
///
/// - `claims:` names the claims to check, as key paths to their properties (`\.oneSeat`, `\.phone.paired` for a
///   member's claim) or as the model's methods (`Model.respondsToEveryone` for a `@Temporal func`). The others
///   are left out: they are not evaluated at all, and the report lists them. Omit both lists to check every claim.
/// - `failing:` names the claims you expect to fail: an invariant or `@Temporal` claim that is violated, a `@Reachable`
///   claim that is not reached. These are selected even when omitted from the first list. `#check` records an
///   issue when a claim it was not told about fails or is left undecided, or a claim in `failing:` does not fail. The
///   search stops at the first failure, so the other claims of such a check are often undecided: check them on their own.
/// - `fairness:` names a `@Fairness` group, which the search assumes instead of the model's own fairness.
/// - `maximumStates:` is the state limit, one million when left out. The report names it.
///
/// The checker runs the model's own compiled methods, so an overflow, a missing dictionary key or a failed
/// `precondition` stops the process that runs it. The check therefore runs in a child process, and such a stop is a
/// finding: the report's outcome is `.crashed`, with what was running, Swift's message, the line it named and the
/// trace to the state the crashing code started from. A check that does not hold records one issue at the `#check`,
/// with the report's text, so the test fails without an assertion; the report still comes back. When no check could
/// run, `#check` records the issue and throws `CheckReportUnavailable`. Child processes exist only on macOS and Linux.
/// On other platforms the test records an issue and checks nothing.
///
/// A model with members (`@Owned` or `@Linked`) is checked the same way: the checker explores its system of members.
@discardableResult @freestanding(expression)
public macro check<Model: CheckableModel>(
    _ model: Model.Type, claims: (Model) -> Any..., failing: (Model) -> Any...,
    fairness: ((Model) -> Any)? = nil, maximumStates: Int = defaultCheckStateLimit
) -> CheckReport = #externalMacro(module: "SwiftTLAModelPluginMacro", type: "CheckMacro")

/// Checks a model that holds copies of a member, `@Owned private(set) var devices: [MemberID<Device>: Device]`.
/// `copies:` bounds each such property: `[\.devices: 3]` lets every `MemberID<Device>` an action takes range over three
/// ids. Ids only compare equal or not, so the check covers every run that holds at most three devices at once, and the
/// report says so. Copies held by a member are named by a key path through it: `[\.kitchen.cooks: 2]` for an owned
/// `kitchen`, `[\.$kitchen.cooks: 2]` for a linked one. Every copies property at any depth needs a bound, and copies of
/// one model need the same bound. The other arguments are those of `#check(_:)`.
@discardableResult @freestanding(expression)
public macro check<Model: CheckableModel>(
    _ model: Model.Type, copies: [PartialKeyPath<Model>: Int], claims: (Model) -> Any..., failing: (Model) -> Any...,
    maximumStates: Int = defaultCheckStateLimit
) -> CheckReport = #externalMacro(module: "SwiftTLAModelPluginMacro", type: "CheckMacro")

/// Checks a model with one configuration. On Swift 6.3 or newer a test can pass its Codable, Sendable
/// parameters in the configuration expression. The child constructs the configuration and the model.
@discardableResult @freestanding(expression)
public macro check<Model: ModelDefinition>(
    _ model: Model.Type, configuration: Model.Configuration, claims: (Model) -> Any..., failing: (Model) -> Any...,
    fairness: ((Model) -> Any)? = nil, maximumStates: Int = defaultCheckStateLimit
) -> CheckReport = #externalMacro(module: "SwiftTLAModelPluginMacro", type: "CheckMacro")

/// Checks a model with members (`@Owned` or `@Linked`) with one configuration: its `let` fields without a value, from which its
/// init builds its members. The other arguments are those of `#check(_:)`.
@discardableResult @freestanding(expression)
public macro check<Model: SystemMemberModel, Spec: SystemSpecification>(
    _ model: Model.Type, configuration: Spec.Configuration, claims: (Model) -> Any..., failing: (Model) -> Any...,
    maximumStates: Int = defaultCheckStateLimit
) -> CheckReport = #externalMacro(module: "SwiftTLAModelPluginMacro", type: "CheckMacro")
    where Model._SwiftTLACheckerSubject == SystemSnapshot<Spec>

/// Checks a model with members, one configuration and copies: `configuration:` as for `#check(_:configuration:)`,
/// `copies:` as for `#check(_:copies:)`. The other arguments are those of `#check(_:)`.
@discardableResult @freestanding(expression)
public macro check<Model: SystemMemberModel, Spec: SystemSpecification>(
    _ model: Model.Type, configuration: Spec.Configuration, copies: [PartialKeyPath<Model>: Int],
    claims: (Model) -> Any..., failing: (Model) -> Any..., maximumStates: Int = defaultCheckStateLimit
) -> CheckReport = #externalMacro(module: "SwiftTLAModelPluginMacro", type: "CheckMacro")
    where Model._SwiftTLACheckerSubject == SystemSnapshot<Spec>

/// Checks an assumption-only model: one with settings and `@Assumption` properties but no state or steps. The check
/// runs the author's own getters, in declaration order, with the configuration given, as the app's Swift would run
/// them. An assumption that is false fails the check; a Swift trap in one, such as a range whose lower bound is above
/// its upper bound, is a crash in that assumption. Without a configuration the model has none.
@discardableResult @freestanding(expression)
public macro check<Model: AssumptionModel>(_ model: Model.Type) -> CheckReport =
    #externalMacro(module: "SwiftTLAModelPluginMacro", type: "AssumptionCheckMacro")

/// Checks an assumption-only model with one configuration. See `#check(_:)` for an assumption-only model.
@discardableResult @freestanding(expression)
public macro check<Model: AssumptionModel>(_ model: Model.Type, configuration: Model.Configuration) -> CheckReport =
    #externalMacro(module: "SwiftTLAModelPluginMacro", type: "AssumptionCheckMacro")

/// Hands the report on. `#check` wraps its expansion in this call, so a test that only wants the check to pass can
/// write `try await #check(Model.self)` without using the report.
@_documentation(visibility: internal)
@discardableResult
public func _checkReport(_ report: CheckReport) -> CheckReport { report }

#if os(macOS) || os(Linux)
/// Runs the check in a child process, records one issue when it finds something and returns the report. `#check`
/// writes the call.
///
/// Swift Testing expands the exit tests at a non-generic call site. Only a stop in linked discovery
/// can request a concrete search. A signal in the check itself is final.
@_documentation(visibility: internal)
public func _checkModel<Owner>(
    named model: String, failing: Set<String>, maximumStates: Int, location: SourceLocation,
    owner _: Owner.Type, reduction: _ModelReduction<Owner>, sentByHolder: String?,
    checking: @Sendable () async -> ExitTest.Result?,
    recovering: @Sendable () async -> ExitTest.Result?,
    replaying: @Sendable (String) async -> ExitTest.Result? = { _ in nil }
) async throws(CheckReportUnavailable) -> CheckReport {
    disableErrorBacktraces()
    // A value only the holder sends has nothing to try here: checking the model alone would pass on no input.
    if let sentByHolder {
        Issue.record(Comment(rawValue: sentByHolder), sourceLocation: location)
        throw CheckReportUnavailable(model: model)
    }
    // A concrete binding can outlive a separately built receiver or template.
    guard reduction.symmetry != nil else {
        Issue.record("Rebuild the complete target for \(model) with SwiftTLAGate before checking it.", sourceLocation: location)
        throw CheckReportUnavailable(model: model)
    }
    // Swift the export could not translate runs only once the purity scan accepts everything it can reach.
    if let untranslated = reduction.untranslated {
        let refusals: [PurityScan.Refusal]
        do { refusals = try UntranslatedSwiftScan.refusals(untranslated) } catch {
            Issue.record(Comment(rawValue: "\(model) runs Swift the export cannot translate, and the purity scan that must "
                + "accept it first could not run: \(error.description)"), sourceLocation: location)
            throw CheckReportUnavailable(model: model)
        }
        if !refusals.isEmpty {
            Issue.record(Comment(rawValue: "\(model) runs Swift the export cannot translate, and the purity scan refuses "
                + "what it reaches:\n" + refusals.map { "  " + $0.description }.joined(separator: "\n")), sourceLocation: location)
            throw CheckReportUnavailable(model: model)
        }
    }
    // Without a result Swift Testing could not run the child, and it has already recorded why.
    guard var checked = await checking() else { throw CheckReportUnavailable(model: model) }
    var site = CheckSite(from: ChildOutput(checked.standardErrorContent).text)
    defer { site?.remove() }
    if case .signal = checked.exitStatus {
        let output = String(decoding: checked.standardOutputContent, as: UTF8.self)
        // An addressed receiver's proof begins at its first real insertion.
        // Only a signal inside the latest open proof requests recovery.
        if let latest = output.ranges(of: ReportOutput.discovery).last,
           !output[latest.upperBound...].contains(ReportOutput.discovered) {
            guard let result = await recovering() else { throw CheckReportUnavailable(model: model) }
            site?.remove()
            site = CheckSite(from: ChildOutput(result.standardErrorContent).text)
            checked = result
        }
    }
    var report: CheckReport
    switch checked.exitStatus {
    case .exitCode(CheckChildExit.reported.rawValue):
        guard let written = ReportOutput.report(in: checked.standardOutputContent) else {
            Issue.record(Comment(rawValue: "The check of \(model) ended, but the child wrote no report it could read.\n"
                + ChildOutput(checked.standardErrorContent).text), sourceLocation: location)
            throw CheckReportUnavailable(model: model)
        }
        report = written
    case .signal(let signal):
        let text = ChildOutput(checked.standardErrorContent).text
        let location = site?.read()
        let recovered = await recoveryTrace(location: location, replaying: replaying)
        report = TraceLog(text).report(model: model, maximumStates: maximumStates, signal: signalName(signal),
                                       failure: RuntimeFailure(text), location: location, trace: recovered.trace,
                                       complete: recovered.complete)
    case .exitCode(CheckChildExit.failed.rawValue):
        Issue.record(Comment(rawValue: ChildOutput(checked.standardErrorContent).message), sourceLocation: location)
        throw CheckReportUnavailable(model: model)
    case .exitCode(let code):
        Issue.record(Comment(rawValue: "The check of \(model) ended with exit code \(code).\n"
            + ChildOutput(checked.standardErrorContent).text), sourceLocation: location)
        throw CheckReportUnavailable(model: model)
    @unknown default:
        Issue.record(Comment(rawValue: "The check of \(model) ended with \(checked.exitStatus).\n"
            + ChildOutput(checked.standardErrorContent).text), sourceLocation: location)
        throw CheckReportUnavailable(model: model)
    }
    if let untranslated = reduction.untranslated, report.untranslatedActions != nil {
        report.untranslatedRuns = try await sampleOrder(untranslated, model: model, first: report, location: location,
                                                        checking: checking)
    }
    if let defect = report.checkerDefect {
        Issue.record(Comment(rawValue: defect + "\n\n" + report.description), sourceLocation: location)
    }
    if let surprise = report.surprise(failing: failing) {
        Issue.record(Comment(rawValue: surprise + report.description), sourceLocation: location)
    }
    return report
}

/// Swift Testing records a backtrace for every Swift error thrown while a test runs. The checker throws for every
/// refused action, so a check in a test is about three times slower with it. The child reads the setting when it
/// starts, so it must be in the environment before the child is spawned: setting it inside the child is too late.
private func disableErrorBacktraces() {
    let name = "SWT_SWIFT_ERROR_BACKTRACING_ENABLED"
    // Another test's thread may read the environment at the same time, so write it only once.
    if getenv(name).map({ String(cString: $0) }) != "0" { _ = setenv(name, "0", 1) }
}

private func signalName(_ signal: CInt) -> String {
    let names: [CInt: String] = [
        SIGILL: "SIGILL", SIGTRAP: "SIGTRAP", SIGABRT: "SIGABRT", SIGBUS: "SIGBUS", SIGFPE: "SIGFPE", SIGSEGV: "SIGSEGV"
    ]
    return names[signal] ?? "signal \(signal)"
}
#endif

/// Records that this platform cannot check a model, then throws: there is no report. `#check` writes the call on
/// platforms without child processes.
@_documentation(visibility: internal)
public func _recordUnsupportedModelCheck(
    named model: String, fileID: String, filePath: String, line: Int, column: Int
) throws(CheckReportUnavailable) -> CheckReport {
    Issue.record(Comment(rawValue: "Model checks run on macOS and Linux test targets. \(model) was not checked here."),
                 sourceLocation: SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column))
    throw CheckReportUnavailable(model: model)
}
