import Foundation
import Testing

@testable import Parakeet

@Suite("MainActor Action Protocols")
struct MainActorActionTests {
  private enum SampleError: Error, Equatable {
    case failed
  }

  @MainActor
  private struct ContextOnlyView: MainActorActionContextProviding {
    let context: TestActionContext

    func makeActionContext() -> TestActionContext {
      MainActor.assertIsolated()
      return context
    }
  }

  @MainActor
  private final class MainActorErrorHandler: MainActorActionErrorHandling {
    var errors: [any Error] = []
    var onError: (@MainActor () -> Void)?

    func handleMainActorActionError(_ error: any Error) {
      MainActor.assertIsolated()
      errors.append(error)
      onError?()
    }
  }

  @MainActor
  private struct ViewWithMainActorHandler: MainActorActionContextProvidingErrorHandling {
    let context: TestActionContext
    let errorHandler: MainActorErrorHandler

    func makeActionContext() -> TestActionContext {
      MainActor.assertIsolated()
      return context
    }

    func makeActionErrorHandler() -> any ActionErrorHandling {
      MainActor.assertIsolated()
      return errorHandler
    }
  }

  @MainActor
  private final class SelfHandlingViewModel: MainActorActionContextProviding, MainActorActionErrorHandling {
    let context = TestActionContext()
    var errors: [any Error] = []

    func makeActionContext() -> TestActionContext {
      MainActor.assertIsolated()
      return context
    }

    func handleMainActorActionError(_ error: any Error) {
      MainActor.assertIsolated()
      errors.append(error)
    }
  }

  private final class LegacyProviderWithMainActorHandler: ActionContextProviding, ActionErrorHandlerProviding, @unchecked Sendable {
    let context = TestActionContext()
    let handler: MainActorErrorHandler

    init(handler: MainActorErrorHandler) {
      self.handler = handler
    }

    func createActionContext() async -> TestActionContext {
      context
    }

    func actionErrorHandler() async -> any ActionErrorHandling {
      handler
    }
  }

  @MainActor
  private struct MainActorViewWithLegacyHandler: MainActorActionContextProviding, MainActorActionErrorHandlerProviding {
    let context: TestActionContext
    let handler: TestActionErrorHandler

    func makeActionContext() -> TestActionContext {
      MainActor.assertIsolated()
      return context
    }

    func makeActionErrorHandler() -> any ActionErrorHandling {
      MainActor.assertIsolated()
      return handler
    }
  }

  @MainActor
  private struct MainActorContextWithNonisolatedErrorHandler: MainActorActionContextProviding, ActionErrorHandlerProviding {
    let context: TestActionContext
    let handler: TestActionErrorHandler

    func makeActionContext() -> TestActionContext {
      MainActor.assertIsolated()
      return context
    }

    nonisolated func actionErrorHandler() async -> any ActionErrorHandling {
      handler
    }
  }

  @Test("MainActorActionContextProviding performs throwing actions without manual MainActor bridges")
  @MainActor
  func contextOnlyPerformsThrowingActions() async throws {
    let context = TestActionContext()
    let view = ContextOnlyView(context: context)

    let result = try await view.perform(ReturningAction())
    #expect(result == "Success")

    await #expect(throws: SampleError.failed) {
      try await view.perform(MainActorVoidFailingAction(error: SampleError.failed))
    }
  }

  @Test("MainActorActionErrorHandling awaits error delivery deterministically for async, Task, and off-main-actor throws")
  @MainActor
  func viewWithMainActorErrorHandlerDeliversDeterministically() async {
    let context = TestActionContext()
    let handler = MainActorErrorHandler()
    let view = ViewWithMainActorHandler(context: context, errorHandler: handler)

    let success = await view.perform(ReturningAction())
    #expect(success == "Success")
    #expect(handler.errors.isEmpty)

    let failed: String? = await view.perform(MainActorReturningFailingAction(error: SampleError.failed))
    #expect(failed == nil)
    #expect(handler.errors.count == 1)
    #expect(handler.errors.first as? SampleError == .failed)

    let successTask: Task<String?, Never> = view.perform(ReturningAction())
    let taskSuccess = await successTask.value
    #expect(taskSuccess == "Success")
    #expect(handler.errors.count == 1)

    let failingTask: Task<String?, Never> = view.perform(MainActorReturningFailingAction(error: SampleError.failed))
    let taskFailure = await failingTask.value
    #expect(taskFailure == nil)
    #expect(handler.errors.count == 2)
    #expect(handler.errors.last as? SampleError == .failed)

    let detachedThrowResult: Void? = await view.perform(OffMainActorThrowingAction(error: SampleError.failed))
    #expect(detachedThrowResult == nil)
    #expect(handler.errors.count == 3)
    #expect(handler.errors.last as? SampleError == .failed)
  }

  @Test("Self-handling MainActorActionErrorHandling ViewModel works without ambiguity and provides default error handler")
  @MainActor
  func selfHandlingViewModelAsyncAndTaskPerform() async {
    let viewModel = SelfHandlingViewModel()
    #expect((viewModel.makeActionErrorHandler() as AnyObject) === viewModel)

    let asyncResult: Void? = await viewModel.perform(MainActorVoidFailingAction(error: SampleError.failed))
    #expect(asyncResult == nil)
    #expect(viewModel.errors.count == 1)
    #expect(viewModel.errors.first as? SampleError == .failed)

    let task: Task<Void?, Never> = viewModel.perform(MainActorVoidFailingAction(error: SampleError.failed))
    let taskResult: Void? = await task.value
    #expect(taskResult == nil)
    #expect(viewModel.errors.count == 2)
    #expect(viewModel.errors.last as? SampleError == .failed)
  }

  @Test("Bridges nonisolated createActionContext, actionErrorHandler, perform, and handleActionError onto MainActor")
  @MainActor
  func offMainActorBridgingAndTaskCancellation() async {
    let context = TestActionContext()
    let handler = MainActorErrorHandler()
    let view = ViewWithMainActorHandler(context: context, errorHandler: handler)

    let bridged = await Task.detached {
      let resolvedContext = await view.createActionContext()
      let resolvedHandler = await view.actionErrorHandler()
      let performed = await view.perform(ReturningAction())
      let failed: String? = await view.perform(MainActorReturningFailingAction(error: SampleError.failed))
      return (resolvedContext === context, (resolvedHandler as AnyObject) === handler, performed, failed)
    }.value

    #expect(bridged.0)
    #expect(bridged.1)
    #expect(bridged.2 == "Success")
    #expect(bridged.3 == nil)
    #expect(handler.errors.count == 1)
    #expect(handler.errors.first as? SampleError == .failed)

    let (deliveredStream, deliveredContinuation) = AsyncStream<Void>.makeStream()
    handler.onError = {
      deliveredContinuation.yield()
    }
    await Task.detached {
      handler.handleActionError(SampleError.failed)
    }.value
    for await _ in deliveredStream {
      break
    }
    handler.onError = nil
    #expect(handler.errors.count == 2)
    #expect(handler.errors.last as? SampleError == .failed)

    let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
    let cancellableTask: Task<Void?, Never> = view.perform(
      SuspendingAction(onStart: { startedContinuation.yield() })
    )
    for await _ in startedStream {
      break
    }
    cancellableTask.cancel()
    let cancelledResult: Void? = await cancellableTask.value
    #expect(cancelledResult == nil)
    #expect(handler.errors.count == 3)
    #expect(handler.errors.last is CancellationError)
  }

  @Test("Interoperates cleanly between legacy ActionContextProviding / ActionErrorHandling and MainActor refinements")
  @MainActor
  func legacyInterop() async {
    let mainActorHandler = MainActorErrorHandler()
    let legacyProvider = LegacyProviderWithMainActorHandler(handler: mainActorHandler)

    let result1: Void? = await legacyProvider.perform(MainActorVoidFailingAction(error: SampleError.failed))
    #expect(result1 == nil)
    #expect(mainActorHandler.errors.count == 1)

    let task1: Task<Void?, Never> = legacyProvider.perform(MainActorVoidFailingAction(error: SampleError.failed))
    let taskResult1: Void? = await task1.value
    #expect(taskResult1 == nil)
    #expect(mainActorHandler.errors.count == 2)

    let legacyHandler = TestActionErrorHandler()
    let mainActorView = MainActorViewWithLegacyHandler(context: TestActionContext(), handler: legacyHandler)
    let result2: String? = await mainActorView.perform(MainActorReturningFailingAction(error: SampleError.failed))
    #expect(result2 == nil)
    #expect(legacyHandler.lastError as? SampleError == .failed)

    let mixedLegacyHandler = TestActionErrorHandler()
    let mixedView = MainActorContextWithNonisolatedErrorHandler(
      context: TestActionContext(),
      handler: mixedLegacyHandler
    )
    let mixedTask: Task<Void?, Never> = mixedView.perform(MainActorVoidFailingAction(error: SampleError.failed))
    let mixedTaskResult: Void? = await mixedTask.value
    #expect(mixedTaskResult == nil)
    #expect(mixedLegacyHandler.lastError as? SampleError == .failed)
  }
}

@Action
struct MainActorVoidFailingAction {
  typealias ActionContext = TestActionContext
  let error: any Error

  func act(withContext context: TestActionContext) async throws {
    throw error
  }
}

@Action
struct MainActorReturningFailingAction {
  typealias ActionContext = TestActionContext
  typealias ActionResponse = String
  let error: any Error

  func act(withContext context: TestActionContext) async throws -> String {
    throw error
  }
}

@Action
struct OffMainActorThrowingAction {
  typealias ActionContext = TestActionContext
  let error: any Error

  func act(withContext context: TestActionContext) async throws {
    try await Task.detached {
      throw error
    }.value
  }
}

@Action
struct SuspendingAction {
  typealias ActionContext = TestActionContext
  let onStart: @Sendable () -> Void

  func act(withContext context: TestActionContext) async throws {
    onStart()
    try await Task.sleep(nanoseconds: 10_000_000_000)
  }
}
