import Foundation

/// A main-actor-isolated refinement of ``ActionErrorHandlerProviding`` for SwiftUI views
/// and other `@MainActor` types that delegate action errors to a handler.
@MainActor
public protocol MainActorActionErrorHandlerProviding: ActionErrorHandlerProviding {
  /// Synchronously returns the error handler responsible for processing action errors on the main actor.
  func makeActionErrorHandler() -> any ActionErrorHandling
}

extension MainActorActionErrorHandlerProviding {
  /// Bridges main-actor error handler lookup to ``ActionErrorHandlerProviding/actionErrorHandler()``.
  nonisolated public func actionErrorHandler() async -> any ActionErrorHandling {
    await makeActionErrorHandler()
  }
}
