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
    case previous = "is the model one move ago"
    case prefix = "prefix length exceeds"
    case range = "range requires"
    case unboundStart = "#anyof needs a selected starting value"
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
    let diagnostic = output[start.upperBound...].lowercased().split(separator: "\n").first {
        $0.contains("fatal error") || $0.contains("precondition failed") || $0.contains("swift runtime failure:")
    }
    if cause == .overflow {
        #expect(diagnostic?.contains("arithmetic overflow") != false, "\(output)", sourceLocation: sourceLocation)
    } else if _isDebugAssertConfiguration() || diagnostic != nil {
        let matches = diagnostic?.contains(cause.rawValue) == true
            && !(cause == .division && diagnostic?.contains(SwiftTrap.remainder.rawValue) == true)
        #expect(matches, "Expected \(cause), got \(output)", sourceLocation: sourceLocation)
    }
}
#endif
