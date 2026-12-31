import AppIntents
import Foundation

/// "Hey Siri, ask AnythingLLM": answers a question with the model selected in the app, without opening it where
/// possible. Also an action in the Shortcuts app, where the full reply is returned for the next step.
@available(iOS 16.4, *)
struct AskAnythingLLMIntent: ForegroundContinuableIntent {
  static var title: LocalizedStringResource = "Ask AnythingLLM"
  static var description = IntentDescription(
    "Ask the model you selected in AnythingLLM a question and get the answer back. The conversation is saved in the app."
  )
  // Replies can draw on calendars and saved memories, so a locked phone has to be unlocked first.
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Question", requestValueDialog: IntentDialog("What would you like to ask?"))
  var question: String

  static var parameterSummary: some ParameterSummary {
    Summary("Ask AnythingLLM \(\.$question)")
  }

  /// iOS ends an intent that runs for about 30 seconds. This leaves time to hand over to the app instead.
  private static let answerTimeout: TimeInterval = 22

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let id = UUID().uuidString
    let reply = await SiriRequestBroker.shared.ask(id: id, question: question, timeout: Self.answerTimeout)

    switch reply.status {
    case .answered:
      return .result(value: reply.answer, dialog: "\(reply.spoken)")
    case .needsApp:
      throw continueInApp(id, "Your on-device model needs AnythingLLM to be open. Continue there?")
    case .timedOut:
      throw continueInApp(id, "This is taking a while. Continue in AnythingLLM?")
    case .notSetUp:
      throw continueInApp(id, "AnythingLLM needs a model before it can answer. Open it to finish setting up?")
    case .failed:
      throw continueInApp(id, "AnythingLLM could not get an answer. Open it to see what went wrong?")
    }
  }

  /// Ends the intent by offering to open the app, which then shows this request's thread.
  private func continueInApp(_ id: String, _ dialog: IntentDialog) -> Error {
    needsToContinueInForegroundError(dialog) {
      SiriRequestBroker.shared.send(["type": "continue", "id": id])
    }
  }
}

/// "Hey Siri, talk to AnythingLLM": opens a new chat with the microphone already listening.
@available(iOS 16.4, *)
struct StartVoiceChatIntent: AppIntent {
  static var title: LocalizedStringResource = "Start Voice Chat"
  static var description = IntentDescription("Open a new AnythingLLM chat and start listening.")
  static var openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult {
    SiriRequestBroker.shared.send(["type": "voice"])
    return .result()
  }
}

/// Phrases Siri knows as soon as the app is installed. Apple requires the app name in every one of them, and a free
/// text parameter cannot be part of a phrase, so Siri asks for the question next.
@available(iOS 16.4, *)
struct AnythingLLMShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: AskAnythingLLMIntent(),
      phrases: [
        "Ask \(.applicationName)",
        "Ask \(.applicationName) a question",
        "Ask \(.applicationName) something",
        "I have a question for \(.applicationName)",
      ],
      shortTitle: "Ask a Question",
      systemImageName: "bubble.left.and.text.bubble.right"
    )
    AppShortcut(
      intent: StartVoiceChatIntent(),
      phrases: [
        "Talk to \(.applicationName)",
        "Start a voice chat in \(.applicationName)",
        "Start a new chat in \(.applicationName)",
      ],
      shortTitle: "Voice Chat",
      systemImageName: "mic"
    )
  }
}
