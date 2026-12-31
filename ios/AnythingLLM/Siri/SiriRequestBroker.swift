import Foundation
import UIKit

/// How a question asked through Siri ended. Raw values are shared with src/siri/handler.ts.
enum SiriReplyStatus: String {
  case answered
  /// The model can only run with the app open (on-device models)
  case needsApp = "needs_app"
  /// Onboarding is unfinished or no model is selected
  case notSetUp = "not_set_up"
  case failed
  /// Set natively: JS had no answer within the time Siri gives us
  case timedOut = "timed_out"
}

struct SiriReply {
  let status: SiriReplyStatus
  /// Full reply as the model wrote it (markdown)
  var answer = ""
  /// Short plain-text version for Siri to read out
  var spoken = ""
}

/// Carries requests from App Intents to JS and replies back.
///
/// An intent can launch the app in the background, before JS is running, so events wait in `outbox` until the JS
/// side subscribes and drains it.
@MainActor
final class SiriRequestBroker {
  static let shared = SiriRequestBroker()

  weak var module: SiriModule?
  private var outbox: [[String: Any]] = []
  private var waiting: [String: CheckedContinuation<SiriReply, Never>] = [:]
  private var backgroundTasks: [String: UIBackgroundTaskIdentifier] = [:]

  private init() {}

  /// Asks JS to answer `question`. Always returns, with `.timedOut` if there is no answer after `timeout` seconds.
  /// JS keeps working on the reply after a timeout, for as long as iOS lets it.
  func ask(id: String, question: String, timeout: TimeInterval) async -> SiriReply {
    beginBackgroundTask(id)
    let timer = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
      if !Task.isCancelled { self?.settle(id, SiriReply(status: .timedOut)) }
    }
    defer { timer.cancel() }
    return await withCheckedContinuation { continuation in
      waiting[id] = continuation
      send(["type": "ask", "id": id, "question": question])
    }
  }

  func send(_ event: [String: Any]) {
    if let module { module.emit(event) } else { outbox.append(event) }
  }

  func drain() -> [[String: Any]] {
    defer { outbox.removeAll() }
    return outbox
  }

  /// JS finished with a request, whether or not Siri is still waiting for it.
  func complete(_ id: String, _ reply: SiriReply) {
    settle(id, reply)
    endBackgroundTask(id)
  }

  private func settle(_ id: String, _ reply: SiriReply) {
    waiting.removeValue(forKey: id)?.resume(returning: reply)
  }

  private func beginBackgroundTask(_ id: String) {
    backgroundTasks[id] = UIApplication.shared.beginBackgroundTask(withName: "siri-ask") { [weak self] in
      MainActor.assumeIsolated { self?.endBackgroundTask(id) }
    }
  }

  private func endBackgroundTask(_ id: String) {
    guard let task = backgroundTasks.removeValue(forKey: id) else { return }
    UIApplication.shared.endBackgroundTask(task)
  }
}
