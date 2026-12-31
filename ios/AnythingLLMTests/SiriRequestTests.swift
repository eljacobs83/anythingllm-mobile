import XCTest
@testable import AnythingLLM

/// Runs inside the real app, so these go through the native broker, the bridge and src/siri.
final class SiriRequestTests: XCTestCase {
  @MainActor
  func testQuestionReachesJSAndComesBack() async {
    // A fresh install has no model, which JS has to report. A timeout means the request never got there.
    let reply = await SiriRequestBroker.shared.ask(id: UUID().uuidString, question: "Hello?", timeout: 60)
    XCTAssertEqual(reply.status, .notSetUp)
  }

  @MainActor
  func testUnansweredQuestionTimesOut() async {
    let module = SiriRequestBroker.shared.module
    SiriRequestBroker.shared.module = nil
    defer {
      _ = SiriRequestBroker.shared.drain()
      SiriRequestBroker.shared.module = module
    }
    let reply = await SiriRequestBroker.shared.ask(id: UUID().uuidString, question: "Hello?", timeout: 0.2)
    XCTAssertEqual(reply.status, .timedOut)
  }
}
