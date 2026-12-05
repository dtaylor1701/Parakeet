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

  @Test("Cancellation-safe perform(_:context:errorHandler:) uses explicit or fallback context and routes non-cancellation errors")
  @MainActor
  func cancellationSafePerformContextAndErrorRouting() async {
    let defaultContext = TestActionContext()
    let explicitContext = TestActionContext()
    let defaultHandler = DispatchTrackingMainActorErrorHandler()
    let overrideHandler = MainActorErrorHandler()
    let spy = SpyMainActorView(context: defaultContext, errorHandler: defaultHandler)

    // 1. Explicit context (async & Task) skips makeActionContext() and returns result.
    let asyncExplicit = await spy.perform(ContextRecordingAction(message: "explicit-async"), context: explicitContext)
    #expect(asyncExplicit == "explicit-async")
    #expect(explicitContext.lastMessage == "explicit-async")
    #expect(defaultContext.lastMessage == nil)
    #expect(spy.makeActionContextCount == 0)
    #expect(spy.makeActionErrorHandlerCount == 0)

    let taskExplicit: Task<String?, Never> = spy.perform(ContextRecordingAction(message: "explicit-task"), context: explicitContext)
    let taskExplicitResult = await taskExplicit.value
    #expect(taskExplicitResult == "explicit-task")
    #expect(explicitContext.lastMessage == "explicit-task")
    #expect(spy.makeActionContextCount == 0)
    #expect(spy.makeActionErrorHandlerCount == 0)

    // 2. Nil context falls back to makeActionContext() for both async & Task (including @discardableResult Void actions).
    let asyncNil = await spy.perform(ContextRecordingAction(message: "fallback-async"), context: nil)
    #expect(asyncNil == "fallback-async")
    #expect(defaultContext.lastMessage == "fallback-async")
    #expect(spy.makeActionContextCount == 1)

    let taskNil: Task<String?, Never> = spy.perform(ContextRecordingAction(message: "fallback-task"), context: nil)
    let taskNilResult = await taskNil.value
    #expect(taskNilResult == "fallback-task")
    #expect(defaultContext.lastMessage == "fallback-task")
    #expect(spy.makeActionContextCount == 2)

    await spy.perform(TestAction(), context: nil)
    #expect(defaultContext.didAct)
    #expect(spy.makeActionContextCount == 3)
    let voidTask: Task<Void?, Never> = spy.perform(TestAction(), context: explicitContext)
    await voidTask.value
    #expect(explicitContext.didAct)
    #expect(spy.makeActionContextCount == 3)

    // 3. Non-cancellation errors route synchronously on MainActor via handleMainActorActionError (not handleActionError),
    //    or via explicit errorHandler override (both MainActor and legacy ActionErrorHandling).
    let mainActorFail: String? = await spy.perform(
      MainActorReturningFailingAction(error: SampleError.failed),
      context: explicitContext
    )
    #expect(mainActorFail == nil)
    #expect(spy.makeActionErrorHandlerCount == 1)
    #expect(defaultHandler.mainActorErrorCount == 1)
    #expect(defaultHandler.nonisolatedErrorCount == 0)
    #expect(defaultHandler.errors.last as? SampleError == .failed)

    let offMainActorFail: Void? = await spy.perform(
      OffMainActorThrowingAction(error: SampleError.failed),
      context: explicitContext,
      errorHandler: overrideHandler
    )
    #expect(offMainActorFail == nil)
    #expect(spy.makeActionErrorHandlerCount == 1)
    #expect(overrideHandler.errors.count == 1)
    #expect(overrideHandler.errors.last as? SampleError == .failed)

    let explicitLegacyHandler = TestActionErrorHandler()
    let explicitLegacyFail: Void? = await spy.perform(
      MainActorVoidFailingAction(error: SampleError.failed),
      context: explicitContext,
      errorHandler: explicitLegacyHandler
    )
    #expect(explicitLegacyFail == nil)
    #expect(spy.makeActionErrorHandlerCount == 1)
    #expect(explicitLegacyHandler.lastError as? SampleError == .failed)

    let legacyHandler = TestActionErrorHandler()
    let legacyView = MainActorViewWithLegacyHandler(context: defaultContext, handler: legacyHandler)
    let legacyFail: String? = await legacyView.perform(
      MainActorReturningFailingAction(error: SampleError.failed),
      context: explicitContext
    )
    #expect(legacyFail == nil)
    #expect(legacyHandler.lastError as? SampleError == .failed)

    legacyHandler.lastError = nil
    let legacyTaskFail: Task<String?, Never> = legacyView.perform(
      MainActorReturningFailingAction(error: SampleError.failed),
      context: nil
    )
    #expect(await legacyTaskFail.value == nil)
    #expect(legacyHandler.lastError as? SampleError == .failed)

    // 4. Task-returning overload with context: nil and errorHandler: nil uses fallbacks for off-MainActor throws.
    let taskFallbackFail: Task<Void?, Never> = spy.perform(
      OffMainActorThrowingAction(error: SampleError.failed),
      context: nil
    )
    let taskFallbackResult: Void? = await taskFallbackFail.value
    #expect(taskFallbackResult == nil)
    #expect(spy.makeActionContextCount == 4)
    #expect(spy.makeActionErrorHandlerCount == 2)
    #expect(defaultHandler.mainActorErrorCount == 2)
    #expect(defaultHandler.nonisolatedErrorCount == 0)

    let failingTask: Task<String?, Never> = spy.perform(
      MainActorReturningFailingAction(error: SampleError.failed),
      context: explicitContext,
      errorHandler: overrideHandler
    )
    let failingTaskResult = await failingTask.value
    #expect(failingTaskResult == nil)
    #expect(spy.makeActionErrorHandlerCount == 2)
    #expect(overrideHandler.errors.count == 2)
    #expect(overrideHandler.errors.last as? SampleError == .failed)

    // 5. Off-MainActor (Task.detached) invocation bridges cleanly to MainActor context & error routing.
    let detachedSuccess = await Task.detached {
      await spy.perform(ContextRecordingAction(message: "detached-ok"), context: nil)
    }.value
    #expect(detachedSuccess == "detached-ok")
    #expect(spy.makeActionContextCount == 5)

    let detachedFail: String? = await Task.detached {
      await spy.perform(MainActorReturningFailingAction(error: SampleError.failed), context: nil)
    }.value
    #expect(detachedFail == nil)
    #expect(spy.makeActionContextCount == 6)
    #expect(spy.makeActionErrorHandlerCount == 3)
    #expect(defaultHandler.mainActorErrorCount == 3)

    // 6. Self-handling MainActorActionErrorHandling ViewModel resolves perform(_:context:) without ambiguity.
    let selfHandling = SelfHandlingViewModel()
    let selfAsyncFail: Void? = await selfHandling.perform(
      MainActorVoidFailingAction(error: SampleError.failed),
      context: nil
    )
    #expect(selfAsyncFail == nil)
    #expect(selfHandling.errors.count == 1)
    let selfTaskFail: Task<Void?, Never> = selfHandling.perform(
      MainActorVoidFailingAction(error: SampleError.failed),
      context: nil
    )
    let selfTaskResult: Void? = await selfTaskFail.value
    #expect(selfTaskResult == nil)
    #expect(selfHandling.errors.count == 2)
  }

  @Test("Cancellation-safe perform(_:context:errorHandler:) suppresses pre-cancelled and mid-flight CancellationError")
  @MainActor
  func cancellationSafePerformSuppressesCancellation() async {
    let defaultContext = TestActionContext()
    let defaultHandler = MainActorErrorHandler()
    let overrideHandler = MainActorErrorHandler()
    let spy = SpyMainActorView(context: defaultContext, errorHandler: defaultHandler)

    // 1. Pre-cancelled async call (scoped child Task & Task.detached) does not resolve context, run action, or call errorHandler.
    var asyncActionRunCount = 0
    let preCancelledAsync: String? = await Task { @MainActor in
      withUnsafeCurrentTask { $0?.cancel() }
      return await spy.perform(
        CountingAction(onRun: { asyncActionRunCount += 1 }),
        context: defaultContext,
        errorHandler: overrideHandler
      )
    }.value
    #expect(preCancelledAsync == nil)
    #expect(asyncActionRunCount == 0)
    #expect(spy.makeActionContextCount == 0)
    #expect(spy.makeActionErrorHandlerCount == 0)
    #expect(defaultHandler.errors.isEmpty)
    #expect(overrideHandler.errors.isEmpty)

    let detachedCounter = ActionRunCounter()
    let preCancelledDetached: String? = await Task.detached {
      withUnsafeCurrentTask { $0?.cancel() }
      return await spy.perform(
        CountingAction(onRun: { detachedCounter.count += 1 }),
        context: nil
      )
    }.value
    #expect(preCancelledDetached == nil)
    #expect(detachedCounter.count == 0)
    #expect(spy.makeActionContextCount == 0)
    #expect(spy.makeActionErrorHandlerCount == 0)

    // 2. Pre-cancelled Task-returning call does not resolve context, run action, or call errorHandler.
    var taskActionRunCount = 0
    let preCancelledTask: Task<String?, Never> = spy.perform(
      CountingAction(onRun: { taskActionRunCount += 1 }),
      context: nil
    )
    preCancelledTask.cancel()
    let preCancelledTaskResult = await preCancelledTask.value
    #expect(preCancelledTaskResult == nil)
    #expect(taskActionRunCount == 0)
    #expect(spy.makeActionContextCount == 0)
    #expect(spy.makeActionErrorHandlerCount == 0)
    #expect(defaultHandler.errors.isEmpty)

    // 3. Mid-flight CancellationError (async direct, async suspending Task cancellation, & Task overload) suppresses error handlers.
    let midFlightAsync: Void? = await spy.perform(
      MainActorVoidFailingAction(error: CancellationError()),
      context: defaultContext,
      errorHandler: overrideHandler
    )
    #expect(midFlightAsync == nil)
    #expect(spy.makeActionErrorHandlerCount == 0)
    #expect(defaultHandler.errors.isEmpty)
    #expect(overrideHandler.errors.isEmpty)

    let (asyncStartedStream, asyncStartedContinuation) = AsyncStream<Void>.makeStream()
    let enclosingAsyncTask = Task { @MainActor in
      await spy.perform(
        SuspendingAction(onStart: { asyncStartedContinuation.yield() }),
        context: nil,
        errorHandler: overrideHandler
      )
    }
    for await _ in asyncStartedStream {
      break
    }
    enclosingAsyncTask.cancel()
    let enclosingAsyncResult: Void? = await enclosingAsyncTask.value
    #expect(enclosingAsyncResult == nil)
    #expect(spy.makeActionContextCount == 1)
    #expect(spy.makeActionErrorHandlerCount == 0)
    #expect(defaultHandler.errors.isEmpty)
    #expect(overrideHandler.errors.isEmpty)

    let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
    let cancellableTask: Task<Void?, Never> = spy.perform(
      SuspendingAction(onStart: { startedContinuation.yield() }),
      context: defaultContext
    )
    for await _ in startedStream {
      break
    }
    cancellableTask.cancel()
    let cancelledResult: Void? = await cancellableTask.value
    #expect(cancelledResult == nil)
    #expect(spy.makeActionErrorHandlerCount == 0)
    #expect(defaultHandler.errors.isEmpty)

    // 4. Self-handling ViewModel suppresses CancellationError via perform(_:context:).
    let selfHandling = SelfHandlingViewModel()
    let selfCancelled: Void? = await selfHandling.perform(
      MainActorVoidFailingAction(error: CancellationError()),
      context: nil
    )
    #expect(selfCancelled == nil)
    #expect(selfHandling.errors.isEmpty)
  }
}

@MainActor
private final class DispatchTrackingMainActorErrorHandler: MainActorActionErrorHandling {
  var errors: [any Error] = []
  var mainActorErrorCount = 0
  var nonisolatedErrorCount = 0

  func handleMainActorActionError(_ error: any Error) {
    MainActor.assertIsolated()
    mainActorErrorCount += 1
    errors.append(error)
  }

  nonisolated func handleActionError(_ error: any Error) {
    Task { @MainActor in
      self.nonisolatedErrorCount += 1
      self.errors.append(error)
    }
  }
}

@MainActor
private final class SpyMainActorView: MainActorActionContextProvidingErrorHandling {
  let context: TestActionContext
  let errorHandler: any ActionErrorHandling
  var makeActionContextCount = 0
  var makeActionErrorHandlerCount = 0

  init(context: TestActionContext, errorHandler: any ActionErrorHandling) {
    self.context = context
    self.errorHandler = errorHandler
  }

  func makeActionContext() -> TestActionContext {
    MainActor.assertIsolated()
    makeActionContextCount += 1
    return context
  }

  func makeActionErrorHandler() -> any ActionErrorHandling {
    MainActor.assertIsolated()
    makeActionErrorHandlerCount += 1
    return errorHandler
  }
}

@Action
struct ContextRecordingAction {
  typealias ActionContext = TestActionContext
  typealias ActionResponse = String
  let message: String

  func act(withContext context: TestActionContext) async throws -> String {
    context.lastMessage = message
    return message
  }
}

@MainActor
private final class ActionRunCounter {
  var count = 0
}

@Action
struct CountingAction {
  typealias ActionContext = TestActionContext
  typealias ActionResponse = String
  let onRun: @MainActor @Sendable () -> Void

  func act(withContext context: TestActionContext) async throws -> String {
    await onRun()
    return "ran"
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
