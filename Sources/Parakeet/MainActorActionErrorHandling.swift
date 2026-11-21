import Foundation

/// A main-actor-isolated refinement of ``ActionErrorHandling`` for UI state containers
/// and view models that process action errors on the main actor.
///
/// Conforming types implement ``handleMainActorActionError(_:)`` directly on `@MainActor`.
/// When actions are executed through `perform(_:)`, Parakeet awaits ``handleMainActorActionError(_:)``
/// directly on the main actor before `perform(_:)` completes. Direct `nonisolated` calls to
/// ``ActionErrorHandling/handleActionError(_:)`` automatically hop onto `@MainActor`.
@MainActor
public protocol MainActorActionErrorHandling: ActionErrorHandling, MainActorActionErrorHandlerProviding {
  /// Processes the provided error on the main actor.
  /// - Parameter error: The error that occurred during action execution.
  func handleMainActorActionError(_ error: any Error)
}

extension MainActorActionErrorHandling {
  /// Default implementation returning `self` as the error handler on the main actor.
  public func makeActionErrorHandler() -> any ActionErrorHandling {
    self
  }

  /// Disambiguates ``ActionErrorHandlerProviding/actionErrorHandler()`` across
  /// ``ActionErrorHandling`` and ``MainActorActionErrorHandlerProviding`` without an extra actor hop.
  nonisolated public func actionErrorHandler() async -> any ActionErrorHandling {
    self
  }

  /// Bridges synchronous ``ActionErrorHandling/handleActionError(_:)`` calls onto the main actor.
  nonisolated public func handleActionError(_ error: any Error) {
    Task { @MainActor in
      self.handleMainActorActionError(error)
    }
  }
}
