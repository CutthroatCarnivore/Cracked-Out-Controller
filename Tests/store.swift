import Foundation
import SQLite3

// Synthetic schema 4 database only. No client, account, or desktop access.
func testStore() throws {
  precondition(validFrameTarget("com.apple.calculator") && validFrameTarget("screen"))
  for target in ["", "screen\n", "com.apple.\n", "a..b", "--url", "../app", "a.b/c"] {
    precondition(!validFrameTarget(target))
  }
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let name = String(repeating: "a", count: 64)
  let folder = root.appendingPathComponent(name)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let path = folder.appendingPathComponent("primary.sqlite3")
  var handle: OpaquePointer?
  guard sqlite3_open(path.path, &handle) == SQLITE_OK, let writer = handle else { fatalError() }
  defer { sqlite3_close(writer) }
  func query(_ sql: String) {
    precondition(sqlite3_exec(writer,sql,nil,nil,nil)==SQLITE_OK, String(cString: sqlite3_errmsg(writer)))
  }
  func rejects<T>(_ work: () throws -> T) {
    do { _ = try work(); fatalError("unexpected success") } catch {}
  }
  query("PRAGMA journal_mode=WAL; PRAGMA user_version=4; CREATE TABLE tasks(id INTEGER PRIMARY KEY,record BLOB NOT NULL)")
  query("INSERT INTO tasks VALUES (3,x'00')")
  let db = try TaskDB(root: root)
  var (ticket, request) = try Ticket.make("中文 test",url:true,store:db)
  try ticket.save(first:true,in:root)
  let loaded = try Ticket.load(ticket.id,in:root)
  precondition(loaded.before == 3 && loaded.requestHash == hashText(request))
  rejects { try ticket.save(first:true,in:root) }
  let reply = "https://example.invalid/Iil1lI/0O?q=llII%2Fa&v=+ix#X"
  let uid = UUID().uuidString
  func put(_ id: Int64 = 4, _ text: String? = nil, _ submission: String? = nil,
           _ state: String = "done", _ source: String = "typed", _ prompt: String? = nil) throws {
    let row = Record(id:id, submission_id:submission ?? uid, request:prompt ?? request,
      source:source, state:state, title:text ?? "OK \(reply) \(ticket.tag)", reason:nil)
    let hex = try JSONEncoder().encode(row).map { String(format:"%02x",$0) }.joined()
    query("INSERT OR REPLACE INTO tasks VALUES (\(id),x'\(hex)')")
  }
  func check(_ state: String, _ text: String? = nil) throws {
    guard let row = try db.lookup(ticket) else { fatalError("missing matching record") }
    let actual = ticket.decode(row)
    precondition(!shouldCapture(false, row, actual.0))
    precondition(shouldCapture(true, row, actual.0) == ["result", "unverified"].contains(state))
    precondition(actual.0 == state && actual.1 == text, actual.0)
  }
  try put(3)
  try put(4,nil,nil,"done","typed",request+"!")
  let absent = try db.lookup(ticket)
  precondition(absent == nil)
  try put(4,nil,nil,"done","voice")
  rejects { try db.lookup(ticket) }
  try put(4,nil,nil,"active")
  try check("pending")
  ticket.row = 4
  ticket.submission = uid
  try ticket.save(first:false,in:root)
  let saved = try Ticket.load(ticket.id,in:root)
  precondition(saved.submission == uid)
  try put()
  try check("result",reply)
  try put(5)
  rejects { try db.lookup(ticket) }
  query("DELETE FROM tasks WHERE id=5")
  try put(4,nil,"changed")
  rejects { try db.lookup(ticket) }
  for title in ["", "OK \(reply)", "OK \(reply) \(ticket.tag)!", "OK abc \(ticket.tag)",
                "OK https://a b \(ticket.tag)", "OK \(reply)\n \(ticket.tag)"] {
    try put(4,title)
    try check("unverified")
  }
  try put(4,"NO 无法完成 \(ticket.tag)")
  try check("failed","无法完成")
  query("PRAGMA user_version=5")
  rejects { try db.lookup(ticket) }
  rejects { try TaskDB(root:root) }
  query("PRAGMA user_version=4")
  try FileManager.default.createDirectory(at:root.appendingPathComponent(String(repeating:"b",count:64)),withIntermediateDirectories:true)
  rejects { try TaskDB(root:root, active: { _ in [] }) }
  rejects { try TaskDB(root:root, active: { _ in [name, String(repeating:"b",count:64)] }) }
  rejects { try TaskDB(root:root, active: { _ in ["unknown"] }) }
  let selected = try TaskDB(root:root, active: { _ in [name] })
  precondition(selected.profile == db.profile)
  print("SQLite, exact reply, correlation, ticket and failure checks passed")
}
