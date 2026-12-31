import Foundation

/// JS side of `SiriRequestBroker`. See src/siri/index.ts.
@objc(SiriModule)
final class SiriModule: RCTEventEmitter {
  private static let eventName = "SiriRequest"

  override static func requiresMainQueueSetup() -> Bool { false }

  override func supportedEvents() -> [String]! { [Self.eventName] }

  override func startObserving() {
    DispatchQueue.main.async { SiriRequestBroker.shared.module = self }
  }

  override func stopObserving() {
    DispatchQueue.main.async {
      if SiriRequestBroker.shared.module === self { SiriRequestBroker.shared.module = nil }
    }
  }

  func emit(_ event: [String: Any]) {
    sendEvent(withName: Self.eventName, body: event)
  }

  /// Requests that arrived before JS subscribed. Each is only returned once.
  @objc(drainRequests:rejecter:)
  func drainRequests(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    DispatchQueue.main.async { resolve(SiriRequestBroker.shared.drain()) }
  }

  @objc(complete:reply:)
  func complete(_ id: String, reply: NSDictionary) {
    let status = (reply["status"] as? String).flatMap(SiriReplyStatus.init(rawValue:)) ?? .failed
    let parsed = SiriReply(
      status: status,
      answer: reply["answer"] as? String ?? "",
      spoken: reply["spoken"] as? String ?? ""
    )
    DispatchQueue.main.async { SiriRequestBroker.shared.complete(id, parsed) }
  }
}
