#if os(macOS) || os(Linux)
import Foundation
import Testing

// A failed exit can also mean a thrown error, a crash in setup, or a crash in
// teardown. Bracket just the operation under test, after establishing its inputs.
private let entered = "entered tested operation\n"
private let returned = "left tested operation\n"

package func atTrap<T>(_ operation: () throws -> T) rethrows {
    FileHandle.standardError.write(Data(entered.utf8))
    defer { FileHandle.standardError.write(Data(returned.utf8)) }
    _ = try operation()
}

package func atAsyncTrap(_ operation: () async -> Void) async {
    FileHandle.standardError.write(Data(entered.utf8))
    defer { FileHandle.standardError.write(Data(returned.utf8)) }
    await operation()
}

package enum SwiftTrap: String {
    case overflow
    case division = "division by zero"
    case remainder = "division by zero in remainder"
    case remainderOverflow = "overflow in remainder"
    case unwrap = "found nil"
    case index = "index out of range"
    case prefix = "prefix length exceeds"
    case range = "range requires"
    case choice = "#choose(from:) found no member"
    case link = "links to a mailbox of another linksystem"
    case inbox = "takes from a mailbox of another linksystem"
}

package func expectTrap(
    _ cause: SwiftTrap, _ child: ExitTest.Result?, sourceLocation: SourceLocation = #_sourceLocation
) {
    guard let child else { return } // The exit expectation already failed.
    let output = String(decoding: child.standardErrorContent, as: UTF8.self)
    guard case .signal(let signal) = child.exitStatus, signal == SIGTRAP || signal == SIGILL,
          let start = output.range(of: entered), !output.contains(returned) else {
        Issue.record("Expected a Swift trap during the operation, got \(child.exitStatus)\n\(output)", sourceLocation: sourceLocation)
        return
    }

    // Checked integer overflow can be a bare trap instruction. Optimized
    // Swift also strips precondition messages. Reject a conflicting diagnostic.
    let diagnostic = output[start.upperBound...].lowercased()
    let reported = diagnostic.contains("fatal error") || diagnostic.contains("precondition failed")
    if cause == .overflow {
        #expect(!reported || diagnostic.contains("arithmetic overflow"), "\(output)", sourceLocation: sourceLocation)
    } else if _isDebugAssertConfiguration() || reported {
        #expect(diagnostic.contains(cause.rawValue), "Expected \(cause), got \(output)", sourceLocation: sourceLocation)
    }
}
#endif
