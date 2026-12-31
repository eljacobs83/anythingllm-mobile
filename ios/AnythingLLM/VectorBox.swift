import Accelerate
import Foundation
import SQLite3

/// Stores document embeddings and finds the closest ones to a query. iOS counterpart of VectorBox.kt, see
/// src/utils/VectorDB.ts.
///
/// Android uses ObjectBox's approximate index. Here vectors live in SQLite and a search compares the query with
/// every vector of the workspace, which is exact and fast enough for the thousands of chunks a phone holds.
@objc(VectorBox)
final class VectorBox: NSObject {
  @objc static func requiresMainQueueSetup() -> Bool { false }

  private struct StoreError: Error { let message: String }

  private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
  /// Shared by every instance of the module (one per JS reload), so the database is opened once.
  private static let queue = DispatchQueue(label: "com.anythingllm.vectorbox", qos: .userInitiated)
  private static var connection: OpaquePointer?

  // MARK: - JS API

  @objc(getCount:rejecter:)
  func getCount(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    run(resolve, reject) { db in try Self.count(db, "SELECT COUNT(*) FROM vectors", []) }
  }

  @objc(workspaceVectorCount:resolver:rejecter:)
  func workspaceVectorCount(_ slug: String, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    run(resolve, reject) { db in try Self.count(db, "SELECT COUNT(*) FROM vectors WHERE workspace_slug = ?", [slug]) }
  }

  @objc(insert:embedding:metadata:resolver:rejecter:)
  func insert(_ slug: String, embedding: [NSNumber], metadata: String?, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    run(resolve, reject) { db in try Self.insert(db, slug, [(embedding, metadata ?? "{}")])[0] }
  }

  @objc(bulkInsert:vectors:resolver:rejecter:)
  func bulkInsert(_ slug: String, vectors: [[String: Any]], resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    run(resolve, reject) { db in
      let rows = try vectors.map { vector -> ([NSNumber], String) in
        guard let embedding = vector["embedding"] as? [NSNumber], !embedding.isEmpty else {
          throw StoreError(message: "Embedding array is empty")
        }
        return (embedding, vector["metadata"] as? String ?? "{}")
      }
      return try Self.insert(db, slug, rows)
    }
  }

  /// Resolves with the `topN` closest vectors, closest first. `score` is the cosine distance (0 = same direction),
  /// as on Android.
  @objc(semanticSearch:query:topN:resolver:rejecter:)
  func semanticSearch(_ slug: String, query: [NSNumber], topN: NSNumber, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    run(resolve, reject) { db in try Self.search(db, slug, query.map(\.floatValue), topN.intValue) }
  }

  @objc(resetVectorsForWorkspace:resolver:rejecter:)
  func resetVectorsForWorkspace(_ slug: String, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    run(resolve, reject) { db in
      try Self.execute(db, "DELETE FROM vectors WHERE workspace_slug = ?", [slug])
      return true
    }
  }

  @objc(deleteVectorsByIds:resolver:rejecter:)
  func deleteVectorsByIds(_ ids: [NSNumber], resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    run(resolve, reject) { db in
      try Self.transaction(db) {
        for id in ids { try Self.execute(db, "DELETE FROM vectors WHERE id = ?", [id.int64Value]) }
      }
      return true
    }
  }

  @objc(reset:rejecter:)
  func reset(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    run(resolve, reject) { db in
      try Self.execute(db, "DELETE FROM vectors", [])
      return true
    }
  }

  private func run(_ resolve: @escaping RCTPromiseResolveBlock, _ reject: @escaping RCTPromiseRejectBlock, _ work: @escaping (OpaquePointer) throws -> Any) {
    Self.queue.async {
      do {
        resolve(try work(try Self.open()))
      } catch {
        reject("ERROR", (error as? StoreError)?.message ?? error.localizedDescription, nil)
      }
    }
  }

  // MARK: - Storage

  private static func open() throws -> OpaquePointer {
    if let connection { return connection }
    let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var db: OpaquePointer?
    guard sqlite3_open(directory.appendingPathComponent("vectors.sqlite").path, &db) == SQLITE_OK, let db else {
      let message = db.map(lastError) ?? "Could not open the vector database"
      sqlite3_close(db)
      throw StoreError(message: message)
    }
    do {
      try execute(db, "CREATE TABLE IF NOT EXISTS vectors (id INTEGER PRIMARY KEY AUTOINCREMENT, workspace_slug TEXT NOT NULL, embedding BLOB NOT NULL, metadata TEXT NOT NULL)", [])
      try execute(db, "CREATE INDEX IF NOT EXISTS vectors_workspace ON vectors (workspace_slug)", [])
    } catch {
      sqlite3_close(db)
      throw error
    }
    connection = db
    return db
  }

  private static func insert(_ db: OpaquePointer, _ slug: String, _ rows: [([NSNumber], String)]) throws -> [NSNumber] {
    var ids: [NSNumber] = []
    try transaction(db) {
      for (embedding, metadata) in rows {
        let blob = embedding.map(\.floatValue).withUnsafeBufferPointer { Data(buffer: $0) }
        try execute(db, "INSERT INTO vectors (workspace_slug, embedding, metadata) VALUES (?, ?, ?)", [slug, blob, metadata])
        ids.append(NSNumber(value: sqlite3_last_insert_rowid(db)))
      }
    }
    return ids
  }

  private static func search(_ db: OpaquePointer, _ slug: String, _ query: [Float], _ topN: Int) throws -> [[String: Any]] {
    guard topN > 0, !query.isEmpty else { return [] }
    let queryNorm = sqrt(vDSP.sumOfSquares(query))
    guard queryNorm > 0 else { return [] }

    var matches: [(id: Int64, distance: Float)] = []
    let scan = try prepare(db, "SELECT id, embedding FROM vectors WHERE workspace_slug = ?", [slug])
    defer { sqlite3_finalize(scan) }
    var vector = [Float](repeating: 0, count: query.count)
    let vectorBytes = query.count * MemoryLayout<Float>.stride
    while try step(db, scan) {
      // A vector of another size came from a different embedding model and cannot be compared.
      guard Int(sqlite3_column_bytes(scan, 1)) == vectorBytes, let bytes = sqlite3_column_blob(scan, 1) else { continue }
      vector.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(start: bytes, count: vectorBytes)) }
      let norm = sqrt(vDSP.sumOfSquares(vector))
      guard norm > 0 else { continue }
      matches.append((sqlite3_column_int64(scan, 0), 1 - vDSP.dot(query, vector) / (queryNorm * norm)))
    }

    return try matches.sorted { $0.distance < $1.distance }.prefix(topN).map { match in
      let row = try prepare(db, "SELECT metadata FROM vectors WHERE id = ?", [match.id])
      defer { sqlite3_finalize(row) }
      let metadata = try step(db, row) ? sqlite3_column_text(row, 0).map { String(cString: $0) } : nil
      return ["id": NSNumber(value: match.id), "metadata": metadata ?? "{}", "score": Double(match.distance)]
    }
  }

  // MARK: - SQLite helpers

  private static func lastError(_ db: OpaquePointer) -> String { String(cString: sqlite3_errmsg(db)) }

  private static func prepare(_ db: OpaquePointer, _ sql: String, _ values: [Any]) throws -> OpaquePointer {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw StoreError(message: lastError(db))
    }
    for (offset, value) in values.enumerated() {
      let index = Int32(offset + 1)
      let result: Int32
      switch value {
      case let text as String: result = sqlite3_bind_text(statement, index, text, -1, transient)
      case let number as Int64: result = sqlite3_bind_int64(statement, index, number)
      case let data as Data: result = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), transient) }
      default: result = SQLITE_MISMATCH
      }
      guard result == SQLITE_OK else {
        sqlite3_finalize(statement)
        throw StoreError(message: "Could not bind value \(index)")
      }
    }
    return statement
  }

  /// Whether the statement produced another row.
  private static func step(_ db: OpaquePointer, _ statement: OpaquePointer) throws -> Bool {
    switch sqlite3_step(statement) {
    case SQLITE_ROW: return true
    case SQLITE_DONE: return false
    default: throw StoreError(message: lastError(db))
    }
  }

  private static func execute(_ db: OpaquePointer, _ sql: String, _ values: [Any]) throws {
    let statement = try prepare(db, sql, values)
    defer { sqlite3_finalize(statement) }
    while try step(db, statement) {}
  }

  private static func count(_ db: OpaquePointer, _ sql: String, _ values: [Any]) throws -> NSNumber {
    let statement = try prepare(db, sql, values)
    defer { sqlite3_finalize(statement) }
    return NSNumber(value: try step(db, statement) ? sqlite3_column_int64(statement, 0) : 0)
  }

  private static func transaction(_ db: OpaquePointer, _ work: () throws -> Void) throws {
    try execute(db, "BEGIN", [])
    do {
      try work()
      try execute(db, "COMMIT", [])
    } catch {
      try? execute(db, "ROLLBACK", [])
      throw error
    }
  }
}
