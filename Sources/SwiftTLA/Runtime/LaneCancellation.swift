/// Cancellation for work on dispatch threads, which run no Swift task. A lane asks the task that started its wave,
/// and a wave started on a lane asks the same task. Work in a task reads its own cancellation too.
package enum LaneCancellation {
    /// Whether the task that started the enclosing wave is cancelled. Nil outside a lane.
    @TaskLocal package static var caller: (@Sendable () -> Bool)?

    package static var isCancelled: Bool {
        Task.isCancelled || caller?() == true
    }

    package static func check() throws {
        if isCancelled { throw CancellationError() }
    }
}
