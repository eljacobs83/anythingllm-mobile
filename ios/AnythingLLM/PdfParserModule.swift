import Foundation
import PDFKit

/// Extracts the text of a PDF. iOS counterpart of PdfParserModule.kt, see src/utils/PDFParser.ts.
@objc(PdfParserModule)
final class PdfParserModule: NSObject {
  @objc static func requiresMainQueueSetup() -> Bool { false }

  @objc(extract:resolver:rejecter:)
  func extract(_ path: String, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    DispatchQueue.global(qos: .userInitiated).async {
      let url = path.hasPrefix("file:") ? URL(string: path) : URL(fileURLWithPath: path)
      guard let url, FileManager.default.fileExists(atPath: url.path) else {
        return reject("FILE_NOT_FOUND", "PDF file not found at path: \(path)", nil)
      }
      guard let document = PDFDocument(url: url) else {
        return reject("IO_ERROR", "Error reading PDF file", nil)
      }
      if document.isEncrypted {
        return reject("ENCRYPTED_PDF", "PDF is encrypted and cannot be processed", nil)
      }

      var text = ""
      for index in 0..<document.pageCount {
        // Page objects are autoreleased. Without a pool a long PDF would hold all of them at once.
        autoreleasepool {
          let page = document.page(at: index)?.string ?? ""
          text += page.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        }
      }
      let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
      resolve([
        "textContent": text,
        "totalPages": document.pageCount,
        "filePath": url.path,
        "fileName": url.lastPathComponent,
        "fileSize": (attributes?[.size] as? NSNumber) ?? 0,
      ] as [String: Any])
    }
  }
}
