import Foundation

/// A main-actor-isolated refinement of ``ActionContextProviding`` for SwiftUI views,
/// view models, and other `@MainActor` types.
///
/// Conforming types implement ``makeActionContext()`` synchronously on the main actor without
/// manually writing a `nonisolated` + `MainActor.run` bridge.
@MainActor
public protocol MainActorActionContextProviding: ActionContextProviding, Sendable
where ActionContext == MainActorActionContext {
  /// The `Sendable` context type created synchronously on the main actor.
  associatedtype MainActorActionContext: Sendable

  /// Synchronously creates and returns a new context for executing an action on the main actor.
  func makeActionContext() -> MainActorActionContext
}

extension MainActorActionContextProviding {
  /// Bridges main-actor context creation to ``ActionContextProviding/createActionContext()``.
  nonisolated public func createActionContext() async -> ActionContext {
    await makeActionContext()
  }
}
