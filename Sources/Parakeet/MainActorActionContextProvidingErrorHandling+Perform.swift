import Foundation

extension MainActorActionContextProviding where Self: MainActorActionErrorHandlerProviding {
  /// Coordinates execution of `action` from the main actor using `context` (or ``makeActionContext()`` when `nil`),
  /// suppressing `CancellationError` and routing any other thrown error to `errorHandler`
  /// (or ``makeActionErrorHandler()`` when `nil`).
  ///
  /// If the current task is already cancelled before execution begins, `perform(_:context:errorHandler:)`
  /// returns `nil` immediately without invoking ``makeActionContext()``, `action`, or the error handler.
  ///
  /// - Parameters:
  ///   - action: The action to execute.
  ///   - context: An optional explicit action context; when `nil`, ``makeActionContext()`` is used.
  ///   - errorHandler: An optional explicit error handler; when `nil`, ``makeActionErrorHandler()`` is used.
  /// - Returns: The result of `action`, or `nil` if cancelled or an error occurred.
  @discardableResult
  public func perform<Action: Actionable>(
    _ action: Action,
    context: MainActorActionContext?,
    errorHandler: (any ActionErrorHandling)? = nil
  ) async -> Action.ActionResponse?
  where Action.ActionContext == MainActorActionContext {
    do {
      try Task.checkCancellation()
      let resolvedContext = context ?? makeActionContext()
      return try await action.act(withContext: resolvedContext)
    } catch is CancellationError {
      return nil
    } catch {
      routeMainActorActionError(error, using: errorHandler)
      return nil
    }
  }

  /// Launches a main-actor `Task` that coordinates execution of `action` with cancellation-safe error handling.
  ///
  /// Context resolution and action execution occur inside the launched `Task` after checking for
  /// cancellation, so cancelling the returned task before it starts avoids calling ``makeActionContext()``.
  ///
  /// - Parameters:
  ///   - action: The action to execute.
  ///   - context: An optional explicit action context; when `nil`, ``makeActionContext()`` is used.
  ///   - errorHandler: An optional explicit error handler; when `nil`, ``makeActionErrorHandler()`` is used.
  /// - Returns: The task performing the action.
  @discardableResult
  public func perform<Action: Actionable>(
    _ action: Action,
    context: MainActorActionContext?,
    errorHandler: (any ActionErrorHandling)? = nil
  ) -> Task<Action.ActionResponse?, Never>
  where Action.ActionContext == MainActorActionContext {
    Task {
      await perform(action, context: context, errorHandler: errorHandler)
    }
  }

  private func routeMainActorActionError(
    _ error: any Error,
    using explicitHandler: (any ActionErrorHandling)?
  ) {
    let handler = explicitHandler ?? makeActionErrorHandler()
    if let mainActorHandler = handler as? any MainActorActionErrorHandling {
      mainActorHandler.handleMainActorActionError(error)
    } else {
      handler.handleActionError(error)
    }
  }
}
