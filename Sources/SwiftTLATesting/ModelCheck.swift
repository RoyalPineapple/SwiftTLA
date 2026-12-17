#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import SwiftTLA
import Testing

/// Checks every state the model can reach and fails the test with what the check finds.
///
/// ```swift
/// @Test func holds() async {
///     await #check(TicketOffice.self)
/// }
/// ```
///
/// The checker runs the model's own compiled methods, so an overflow, a missing dictionary key or a failed `precondition`
/// in an action stops the process that runs it. The check therefore runs in a child process, and such a stop is a
/// finding: the test names the action, its arguments and the state it started from, with the trace to that state.
/// Child processes exist only on macOS and Linux. On other platforms the test records an issue and checks nothing.
/// The default `maximumStates` is the same as `checkStateLimit`, which the child uses when the argument is left out.
@freestanding(expression)
public macro check<Model: ModelDefinition>(_ model: Model.Type, maximumStates: Int = 1_000_000) =
    #externalMacro(module: "SwiftTLAModelPluginMacro", type: "CheckMacro")

/// Checks a model with one configuration. The configuration is copied into the child process's code as written, so it
/// may use types and literals but not the test's local values.
@freestanding(expression)
public macro check<Model: ModelDefinition>(
    _ model: Model.Type, configuration: Model.Configuration, maximumStates: Int = 1_000_000
) = #externalMacro(module: "SwiftTLAModelPluginMacro", type: "CheckMacro")

#if os(macOS) || os(Linux)
/// Runs the check in a child process and records one issue for what it finds. `#check` writes the call.
///
/// `checking` and `tracing` are the two `#expect(processExitsWith:)` calls, which Swift Testing accepts only outside
/// generic code. `tracing` runs only when the first child dies by a signal.
@_documentation(visibility: internal)
public func _checkModel(
    named model: String, fileID: String, filePath: String, line: Int, column: Int,
    checking: @Sendable () async -> ExitTest.Result?, tracing: @Sendable () async -> ExitTest.Result?
) async {
    disableErrorBacktraces()
    // Without a result Swift Testing could not run the child, and it has already recorded why.
    guard let checked = await checking() else { return }
    let finding: String
    switch checked.exitStatus {
    case .exitCode(CheckChildExit.held.rawValue):
        return
    case .exitCode(CheckChildExit.failed.rawValue):
        finding = ChildOutput(checked.standardErrorContent).message
    case .exitCode(let code):
        finding = "The check of \(model) ended with exit code \(code).\n" + ChildOutput(checked.standardErrorContent).text
    case .signal(let signal):
        let traced = await tracing()
        finding = trapFinding(model: model, signal: signal, checked: checked, traced: traced)
    @unknown default:
        finding = "The check of \(model) ended with \(checked.exitStatus).\n" + ChildOutput(checked.standardErrorContent).text
    }
    Issue.record(Comment(rawValue: finding),
                 sourceLocation: SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column))
}

/// Swift Testing records a backtrace for every Swift error thrown while a test runs. The checker throws for every
/// refused action, so a check in a test is about three times slower with it. The child reads the setting when it
/// starts, so it must be in the environment before the child is spawned: setting it inside the child is too late.
private func disableErrorBacktraces() {
    let name = "SWT_SWIFT_ERROR_BACKTRACING_ENABLED"
    // Another test's thread may read the environment at the same time, so write it only once.
    if getenv(name).map({ String(cString: $0) }) != "0" { _ = setenv(name, "0", 1) }
}

/// The issue for a child that died by a signal, built from the traced second run.
private func trapFinding(model: String, signal: CInt, checked: ExitTest.Result, traced: ExitTest.Result?) -> String {
    let stopped = "The process stopped with \(signalName(signal))."
    guard let traced else {
        return "\(model) trapped during its check. \(stopped) The traced rerun could not start."
            + runtimeMessages(checked.standardErrorContent)
    }
    switch traced.exitStatus {
    case .signal:
        return TraceLog(ChildOutput(traced.standardErrorContent).text)
            .finding(model: model, detail: runtimeMessages(traced.standardErrorContent)) + "\n" + stopped
    case .exitCode(CheckChildExit.held.rawValue):
        // The traced run visits the states in its own order and stops at the state limit like the check does,
        // so it can miss a trap that depends on which states the check reached first.
        return "\(model) trapped during its check, but the traced rerun finished without a trap. \(stopped)"
            + runtimeMessages(checked.standardErrorContent)
    default:
        return "\(model) trapped during its check. \(stopped) The traced rerun ended with \(traced.exitStatus): "
            + ChildOutput(traced.standardErrorContent).message + runtimeMessages(checked.standardErrorContent)
    }
}

/// The lines the Swift runtime writes when it stops a program, such as `Fatal error: Unexpectedly found nil`.
private func runtimeMessages(_ standardError: [UInt8]) -> String {
    let markers = ["Fatal error", "Precondition failed", "Assertion failed", "Program crashed"]
    let lines = String(decoding: standardError, as: UTF8.self).split(separator: "\n")
        .filter { line in markers.contains { line.contains($0) } }
        .prefix(3)
    return lines.isEmpty ? "" : "\nThe runtime said:\n" + lines.map { "  " + $0 }.joined(separator: "\n")
}

private func signalName(_ signal: CInt) -> String {
    let names: [CInt: String] = [
        SIGILL: "SIGILL", SIGTRAP: "SIGTRAP", SIGABRT: "SIGABRT", SIGBUS: "SIGBUS", SIGFPE: "SIGFPE", SIGSEGV: "SIGSEGV"
    ]
    return "signal \(signal)" + (names[signal].map { " (\($0))" } ?? "")
}
#endif

/// Records that this platform cannot check a model. `#check` writes the call on platforms without child processes.
@_documentation(visibility: internal)
public func _recordUnsupportedModelCheck(named model: String, fileID: String, filePath: String, line: Int, column: Int) {
    Issue.record(Comment(rawValue: "Model checks run on macOS and Linux test targets. \(model) was not checked here."),
                 sourceLocation: SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column))
}
