import Foundation
import WebKit

/// Loads a page off screen and returns its text. iOS counterpart of WebScraperModule.kt, see
/// src/utils/ToolsManager/tools/webScraping/webscraper.ts.
@objc(WebScraperModule)
final class WebScraperModule: NSObject {
  @objc static func requiresMainQueueSetup() -> Bool { false }

  /// Keeps running scrapes alive: WKWebView only holds its delegate weakly. Main thread only.
  private var running: [ObjectIdentifier: PageScrape] = [:]

  @objc(scrape:resolver:rejecter:)
  func scrape(_ url: String, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    guard let target = URL(string: url) else { return reject("SCRAPE_ERROR", "Invalid URL", nil) }
    DispatchQueue.main.async {
      let scrape = PageScrape(url: target)
      self.running[ObjectIdentifier(scrape)] = scrape
      scrape.start { result in
        self.running.removeValue(forKey: ObjectIdentifier(scrape))
        switch result {
        case .success(let page): resolve(page)
        case .failure(let error): reject(error.code, error.message, nil)
        }
      }
    }
  }
}

private struct ScrapeError: Error {
  let code: String
  let message: String
}

private final class PageScrape: NSObject, WKNavigationDelegate {
  private static let timeout: TimeInterval = 30
  /// Quiet time after the last finished load before the page is read, so client-rendered pages can settle.
  private static let settleDelay: TimeInterval = 0.8

  private let url: URL
  private let webView: WKWebView
  private var completion: ((Result<[String: Any], ScrapeError>) -> Void)?
  private var settleTimer: Timer?
  private var timeoutTimer: Timer?

  init(url: URL) {
    self.url = url
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    // A real size: some pages lay out no text at all in an empty viewport.
    webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
    super.init()
    webView.navigationDelegate = self
  }

  func start(_ completion: @escaping (Result<[String: Any], ScrapeError>) -> Void) {
    self.completion = completion
    timeoutTimer = Timer.scheduledTimer(withTimeInterval: Self.timeout, repeats: false) { [weak self] _ in
      self?.finish(.failure(ScrapeError(code: "TIMEOUT_ERROR", message: "Scraping timed out after \(Int(Self.timeout)) seconds")))
    }
    webView.load(URLRequest(url: url))
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    // Redirects and client-side routing finish more than once. Read the page after the last one.
    settleTimer?.invalidate()
    settleTimer = Timer.scheduledTimer(withTimeInterval: Self.settleDelay, repeats: false) { [weak self] _ in self?.read() }
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    fail(error)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    fail(error)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    finish(.failure(ScrapeError(code: "SCRAPE_ERROR", message: "The page stopped responding")))
  }

  private func fail(_ error: Error) {
    // Reported when a page replaces its own navigation, eg. a script redirect. The next load follows.
    if (error as NSError).code == NSURLErrorCancelled { return }
    finish(.failure(ScrapeError(code: "SCRAPE_ERROR", message: error.localizedDescription)))
  }

  private func read() {
    let script = "({ title: document.title, content: document.body ? document.body.innerText : '', url: window.location.href })"
    webView.evaluateJavaScript(script) { [weak self] value, error in
      guard let self else { return }
      guard let page = value as? [String: Any] else {
        return self.finish(.failure(ScrapeError(code: "SCRAPE_ERROR", message: error?.localizedDescription ?? "Could not read the page")))
      }
      self.finish(.success(page))
    }
  }

  private func finish(_ result: Result<[String: Any], ScrapeError>) {
    guard let completion else { return }
    self.completion = nil
    settleTimer?.invalidate()
    timeoutTimer?.invalidate()
    webView.navigationDelegate = nil
    webView.stopLoading()
    completion(result)
  }
}
