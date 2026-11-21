import Foundation
import Testing

@testable import Parakeet

@Suite("Parakeet Tests")
struct ParakeetTests {
  @Test func simpleAction() async throws {
    let context = TestActionContext()
    let action = TestAction()

    try await action.act(withContext: context)
    #expect(context.didAct)
  }

  @Test func performActionInContext() async {
    let provider = TestProvider()
    let action = TestAction()

    await provider.perform(action)
    #expect(provider.context.didAct)
  }

  @Test func performActionWithErrorHandler() async {
    let provider = TestProvider()
    let action = TestAction()

    await provider.perform(action)
    #expect(provider.context.didAct)

    let failingResult: Void? = await provider.perform(LegacyFailingAction())
    #expect(failingResult == nil)
    #expect(provider.errorLogger.lastError as? LegacySampleError == .boom)

    let view = ViewType()
    let viewTask: Task<Void?, Never> = view.perform(LegacyFailingAction())
    let viewResult: Void? = await viewTask.value
    #expect(viewResult == nil)
    let capturedError = await MainActor.run { view.errorLogger.lastError }
    #expect(capturedError as? LegacySampleError == .boom)
  }

  @Test func actionWithMacro() async {
    let provider = TestProvider()
    let action = MacroAction(message: "Hello")

    await provider.perform(action)
    #expect(provider.context.lastMessage == "Hello")
  }

  @Test func actionWithReturnValue() async {
    let provider = TestProvider()
    let action = ReturningAction()

    let result = await provider.perform(action)
    #expect(result == "Success")
  }
}

final class TestActionContext: @unchecked Sendable {
  private let lock = NSLock()
  private var _didAct = false
  private var _lastMessage: String?

  var didAct: Bool {
    get {
      lock.lock()
      defer { lock.unlock() }
      return _didAct
    }
    set {
      lock.lock()
      defer { lock.unlock() }
      _didAct = newValue
    }
  }

  var lastMessage: String? {
    get {
      lock.lock()
      defer { lock.unlock() }
      return _lastMessage
    }
    set {
      lock.lock()
      defer { lock.unlock() }
      _lastMessage = newValue
    }
  }
}

@Action
struct MacroAction {
  typealias ActionContext = TestActionContext
  let message: String

  func act(withContext context: TestActionContext) async throws {
    context.lastMessage = message
  }
}

@Action
struct ReturningAction {
  typealias ActionContext = TestActionContext
  typealias ActionResponse = String

  func act(withContext context: TestActionContext) async throws -> String {
    return "Success"
  }
}

enum LegacySampleError: Error, Equatable {
  case boom
}

struct LegacyFailingAction: Actionable {
  typealias ActionContext = TestActionContext

  func act(withContext context: TestActionContext) async throws {
    throw LegacySampleError.boom
  }
}

struct TestAction: Actionable {
  typealias ActionContext = TestActionContext

  func act(withContext context: TestActionContext) async throws {
    context.didAct = true
  }
}

final class TestProvider: ActionContextProviding, ActionErrorHandlerProviding, @unchecked Sendable {
  let context = TestActionContext()
  let errorLogger = TestActionErrorHandler()

  func createActionContext() async -> TestActionContext {
    return context
  }

  func actionErrorHandler() async -> any ActionErrorHandling {
    return errorLogger
  }
}

final class TestActionErrorHandler: ActionErrorHandling, @unchecked Sendable {
  var lastError: (any Error)?

  func handleActionError(_ error: any Error) {
    lastError = error
  }
}

@MainActor
struct ViewType: ActionContextProviding, ActionErrorHandlerProviding {
  @MainActor
  let context = TestActionContext()
  
  @MainActor
  let errorLogger = TestActionErrorHandler()
  
  nonisolated func createActionContext() async -> TestActionContext {
    return await MainActor.run { context }
  }
  
  nonisolated func actionErrorHandler() async -> any ActionErrorHandling {
    return await MainActor.run { errorLogger }
  }
}
