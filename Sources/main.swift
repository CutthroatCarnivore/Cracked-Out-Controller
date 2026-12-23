// Engine for Cutthroat Carnivore's Cracked Out Controller.
// Modified from skydive-cli 0.3.0, Copyright (c) 2026 Wangnov, MIT License.
// https://github.com/Wangnov/skydive-cli (full text in LICENSE-skydive-cli)
import AppKit
import ApplicationServices
import SQLite3
import CryptoKit

typealias E = AXUIElement
func get(_ e: E, _ key: String) -> AnyObject? {
  var v: CFTypeRef?
  AXUIElementCopyAttributeValue(e, "AX" + key as CFString, &v)
  return v
}
func str(_ e: E, _ k: String) -> String { get(e, k) as? String ?? "" }
func kids(_ e: E, _ k: String = "Children") -> [E] { get(e, k) as? [E] ?? [] }
func label(_ e: E) -> String {
  ["Title", "Description", "Help", "Value", "Identifier"].map { str(e, $0) }.filter { !$0.isEmpty }
    .joined(separator: "|")
}
func finish(_ object: [String: Any], _ code: Int32 = 0) -> Never {
  CC.emit(CC.record(object), code)
  exit(code)
}
func fail(_ reason: String) -> Never { finish(["error": reason], 1) }
// A visible launcher can temporarily expose only its window, without the Instructions field.
// Never toggle Hide Composer to recover: doing so can discard a draft.
enum ComposerStep { case ready, wait, show, raiseLauncher, stop }

func composerStep(
  idle: Bool, hasField: Bool, canShow: Bool, bareLauncher: Bool, attempt: Int,
  triedShow: Bool, triedRaise: Bool
) -> ComposerStep {
  guard idle else { return .stop }
  if hasField { return .ready }
  if canShow && !triedShow { return .show }
  if bareLauncher && attempt >= 6 && !triedRaise { return .raiseLauncher }
  return .wait
}

let version = "1.0.0-beta.1"
let fm = FileManager.default
let cliRoot = ProcessInfo.processInfo.environment["CRACKED_STATE_DIR"].map { URL(fileURLWithPath: $0) }
  ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CrackedOutController")
let ticketDir = cliRoot.appendingPathComponent("tickets-v1")
let storeRoot = fm.homeDirectoryForCurrentUser.appendingPathComponent(
  "Library/Application Support/com.openai.sky.dive/Tasks")

struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
func hashText(_ s: String) -> String {
  Data(SHA256.hash(data: Data(s.utf8))).base64EncodedString()
}
func checkedFile(_ path: URL, directory: Bool = false, privateMode: Bool = false) throws -> stat {
  var info = stat()
  guard lstat(path.path, &info) == 0, info.st_uid == getuid(),
    (info.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG),
    !privateMode || info.st_mode & 0o077 == 0
  else { throw Problem("A state file has the wrong type, owner or permissions.") }
  return info
}
func validID(_ id: String) -> Bool {
  id.utf8.count == 8 && id.range(of: #"^ZK[0-9]{6}\z"#, options: .regularExpression) != nil
}
struct Record: Codable {
  let id: Int64
  let submission_id: String
  let request: String
  let source: String
  let state: String
  let title: String?
  let reason: String?
}

// The original request and reply stay in the client. Store only correlation metadata.
struct Ticket: Codable {
  let id: String
  let profile: String
  let before: Int64
  let requestHash: String
  let tag: String
  let url: Bool
  var row: Int64?
  var submission: String?

  static func make(_ task: String, url: Bool, store: TaskDB) throws -> (Ticket, String) {
    var id: String
    repeat { id = "ZK" + String(Int.random(in: 100000...999999)) }
    while fm.fileExists(atPath: ticketDir.appendingPathComponent(id + ".json").path)
    let tag = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))
    let value = url ? "<original URL>" : "<answer>"
    let request = task + " Finish by setting the task title to exactly 'OK \(value) \(tag)'. "
      + "Replace the angle-bracket placeholder with the exact single-line answer. "
      + "On failure set title 'NO <reason> \(tag)'. Use the task title only. "
      + "Do not draw, speak, type or paste the reply into any app."
    let ticket = Ticket(id: id, profile: store.profile, before: try store.highWater(),
                        requestHash: hashText(request), tag: tag, url: url)
    return (ticket, request)
  }
  func save(first: Bool, in dir: URL = ticketDir) throws {
    let path = dir.appendingPathComponent(id + ".json")
    let bytes = try JSONEncoder().encode(self)
    if first { try bytes.write(to: path, options: .withoutOverwriting) }
    else { try bytes.write(to: path, options: .atomic) }
  }
  static func load(_ id: String, in dir: URL = ticketDir) throws -> Ticket {
    guard validID(id) else { throw Problem("That is not a valid step ID.") }
    let path = dir.appendingPathComponent(id + ".json")
    let info = try checkedFile(path, privateMode: true)
    guard info.st_size < 16384 else { throw Problem("The step record is too large.") }
    let t = try JSONDecoder().decode(Ticket.self, from: Data(contentsOf: path))
    guard t.id == id, t.before >= 0, t.tag.utf8.count == 16, t.tag.allSatisfy(\.isHexDigit),
      (t.row == nil) == (t.submission == nil)
    else { throw Problem("The step record does not match.") }
    return t
  }
  func decode(_ record: Record) -> (String, String?) {
    let failed = ["failed", "cancelled", "canceled", "stopped", "error", "interrupted"]
    if failed.contains(record.state) || failed.contains(record.reason ?? "") { return ("failed", nil) }
    guard record.state == "done" else { return ("pending", nil) }
    let title = record.title ?? ""
    let end = " " + tag
    let ok = title.hasPrefix("OK ")
    guard title.utf8.count <= 65536, title.count > 3 + end.count,
      ok || title.hasPrefix("NO "), title.hasSuffix(end),
      title.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    else { return ("unverified", nil) }
    let raw = String(title.dropFirst(3).dropLast(end.count))
    guard !raw.isEmpty, raw.trimmingCharacters(in: .whitespaces) == raw, !raw.contains(tag),
      !["<answer>", "<original URL>", "<reason>"].contains(raw)
    else { return ("unverified", nil) }
    if ok && url {
      guard !raw.contains("\\"), raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
        let parts = URLComponents(string: raw),
        ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), !(parts.host ?? "").isEmpty
      else { return ("unverified", nil) }
    }
    return (ok ? "result" : "failed", raw)
  }
}

final class TaskDB {
  private let db: OpaquePointer
  private let file: URL
  let profile: String
  static let invalid = Problem("Can't read Skydive's task list. Open Skydive in ChatGPT and finish its setup. If it is already open, a Skydive update may have changed its format.")
  static func identity(_ file: URL) throws -> String {
    let info = try checkedFile(file)
    return hashText("\(file.path)\n\(info.st_dev):\(info.st_ino)")
  }
  static func openProfiles(_ root: URL) throws -> Set<String> {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.dive")
    guard apps.count == 1 else { throw invalid }
    let proc = Process(), pipe = Pipe()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    proc.arguments = ["-nP", "-a", "-p", String(apps[0].processIdentifier), "-Fn"]
    proc.standardOutput = pipe
    proc.standardError = FileHandle.nullDevice
    try proc.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0, !apps[0].isTerminated else { throw invalid }
    let prefix = "n" + root.path + "/"
    return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
      guard line.hasPrefix(prefix) else { return nil }
      let parts = line.dropFirst(prefix.count).split(separator: "/")
      return parts.count == 2 && parts[1] == "primary.sqlite3" ? String(parts[0]) : nil
    })
  }
  init(root: URL = storeRoot, active: (URL) throws -> Set<String> = TaskDB.openProfiles) throws {
    _ = try checkedFile(root, directory: true)
    let names = try fm.contentsOfDirectory(atPath: root.path).filter {
      $0.utf8.count == 64 && $0.allSatisfy(\.isHexDigit)
    }
    let candidates = Set(names)
    let selected = names.count > 1 ? try active(root) : candidates
    guard selected.count == 1, let name = selected.first, candidates.contains(name) else { throw Self.invalid }
    let folder = root.appendingPathComponent(name)
    _ = try checkedFile(folder, directory: true)
    for suffix in ["-wal", "-shm"] {
      _ = try checkedFile(folder.appendingPathComponent("primary.sqlite3" + suffix))
    }
    file = folder.appendingPathComponent("primary.sqlite3")
    profile = try Self.identity(file)
    var handle: OpaquePointer?
    guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let h = handle
    else { sqlite3_close(handle); throw Self.invalid }
    db = h
    sqlite3_busy_timeout(h, 800)
    guard sqlite3_db_readonly(h, "main") == 1,
      sqlite3_exec(h, "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF", nil, nil, nil) == SQLITE_OK,
      try scalar("PRAGMA user_version") == 4,
      try scalar("SELECT count(*) FROM sqlite_master WHERE name='tasks' AND type='table'") == 1,
      try scalar("SELECT count(*) FROM pragma_table_info('tasks') WHERE (name='id' AND type='INTEGER' AND pk=1) OR (name='record' AND type='BLOB')") == 2
    else { throw Self.invalid }
  }
  deinit { sqlite3_close(db) }
  private func prepare(_ sql: String) throws -> OpaquePointer {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let result = stmt
    else { throw Self.invalid }
    return result
  }
  private func scalar(_ sql: String) throws -> Int64 {
    let stmt = try prepare(sql)
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_step(stmt) == SQLITE_ROW else { throw Self.invalid }
    return sqlite3_column_int64(stmt, 0)
  }
  func highWater() throws -> Int64 { try scalar("SELECT IFNULL(MAX(id),0) FROM tasks") }

  func lookup(_ ticket: Ticket) throws -> Record? {
    guard profile == ticket.profile, try Self.identity(file) == profile,
      try scalar("PRAGMA user_version") == 4, try highWater() >= ticket.before
    else { throw Problem("Skydive's task list was switched or reset.") }
    let stmt = try prepare("""
      SELECT id, record FROM tasks
      WHERE id > ?1 AND instr(CAST(record AS TEXT), ?2) > 0
      """)
    defer { sqlite3_finalize(stmt) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    guard sqlite3_bind_int64(stmt, 1, ticket.before) == SQLITE_OK,
      sqlite3_bind_text(stmt, 2, ticket.tag, -1, transient) == SQLITE_OK
    else { throw Self.invalid }
    var matched: Record?
    while true {
      let code = sqlite3_step(stmt)
      if code == SQLITE_DONE { break }
      guard code == SQLITE_ROW, let ptr = sqlite3_column_blob(stmt, 1) else { throw Self.invalid }
      let n = Int(sqlite3_column_bytes(stmt, 1))
      guard (1...1048576).contains(n) else { throw Self.invalid }
      let record = try JSONDecoder().decode(Record.self, from: Data(bytes: ptr, count: n))
      if hashText(record.request) != ticket.requestHash { continue }
      guard matched == nil, record.id == sqlite3_column_int64(stmt, 0),
        record.source == "typed", !record.submission_id.isEmpty,
        ticket.row == nil || (ticket.row == record.id && ticket.submission == record.submission_id)
      else { throw Problem("More than one Skydive task matches this step, or it changed.") }
      matched = record
    }
    if ticket.row != nil && matched == nil { throw Problem("The Skydive task for this step is missing or changed.") }
    return matched
  }
}

func validFrameTarget(_ target: String) -> Bool {
  target == "screen" || (target.utf8.count <= 255 &&
    target.range(of: #"\A[A-Za-z0-9][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*)+\z"#, options: .regularExpression) != nil)
}

func shouldCapture(_ requested: Bool, _ record: Record, _ status: String) -> Bool {
  requested && record.state == "done" && status != "failed"
}

#if CRACKED_TESTS
umask(0o077)
testComposer()
try testStore()
testRules()
#else
func capture(_ id: String, target: String, reply: String?, idle: () -> Bool) -> Never {
  let dir = ticketDir
  var opts = ["-x", "-o"]
  if target == "screen" {
    opts.append("-m")
  } else {
    let pids = Set(
      NSRunningApplication.runningApplications(withBundleIdentifier: target).map {
        $0.processIdentifier
      })
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], 0) as? [[String: Any]] ?? []
    guard
      let w = windows.first(where: {
        pids.contains($0["kCGWindowOwnerPID"] as? Int32 ?? -1) && $0["kCGWindowLayer"] as? Int == 0
      }), let num = w["kCGWindowNumber"] as? Int
    else { finish(["id": id, "state": "window_unavailable", "target": target], 2) }
    opts.append("-l" + String(num))
  }
  let url = dir.appendingPathComponent(id + ".png")
  let tmp = dir.appendingPathComponent(UUID().uuidString + ".png")
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  process.arguments = opts + [tmp.path]
  do {
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0, NSImage(contentsOf: tmp) != nil, idle() else {
      throw CocoaError(.fileReadUnknown)
    }
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
    try fm.moveItem(at: tmp, to: url)
    var shot: [String: Any] = [
      "id": id, "state": "frame_ready", "path": url.path, "target": target,
      "source": "macos_snapshot",
    ]
    if let reply { shot["text"] = reply }
    finish(shot)
  } catch {
    try? fm.removeItem(at: tmp)
    finish(["id": id, "state": "capture_failed"], 2)
  }
}

// The front end checks the rules first and only ever returns: status | frame TARGET TASK | result ID
let args = CC.front(Array(CommandLine.arguments.dropFirst()))
let command = args[0]
let frame = command == "frame"

func poll(_ store: TaskDB, _ ticket: inout Ticket, idle: ((Int64) -> Bool)? = nil) throws -> Never {
  let began = ProcessInfo.processInfo.systemUptime
  let until = began + 90
  var grace: TimeInterval?
  while true {
    let now = ProcessInfo.processInfo.systemUptime
    var state = "unconfirmed"
    if let row = try store.lookup(ticket) {
      if ticket.row == nil {
        ticket.row = row.id
        ticket.submission = row.submission_id
        try ticket.save(first: false)
      }
      let (status, value) = ticket.decode(row)
      state = status
      if shouldCapture(frame, row, state), let idle {
        if idle(row.id) {
          usleep(250000)
          if idle(row.id) { capture(ticket.id, target: args[1], reply: state == "result" ? value : nil) { idle(row.id) } }
        }
        state = "pending"
      }
      if state == "result" || state == "failed" {
        var obj: [String: Any] = ["id": ticket.id, "state": state, "task_id": row.id,
          "submission_id": row.submission_id, "request_matched": true, "source": "skydive_task_title"]
        if let value { obj["text"] = value }
        finish(obj, state == "result" ? 0 : 2)
      }
      if state == "unverified" && grace == nil { grace = now + 2.5 }
    }
    if command == "result" || now > until || now > (grace ?? .infinity)
      || (ticket.row == nil && now > began + CC.pickupLimit) {
      if state == "pending" && command != "result" { state = "timeout" }
      finish(["id": ticket.id, "state":state, "warning":"No confirmed answer. It may still have worked. Look at the app before you send anything again."], 2)
    }
    usleep(320000)
  }
}

func run() throws -> Never {
  umask(0o077)
  var store: TaskDB?
  if command == "status" {
    store = try? TaskDB()
  } else {
    store = try TaskDB()
    for path in [cliRoot, ticketDir] {
      try fm.createDirectory(at: path, withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
      _ = try checkedFile(path, directory: true, privateMode: true)
    }
  }
  var held: Int32 = -1
  if command != "status", let db = store {
    if !frame {
      var saved = try Ticket.load(args[1])
      do { try poll(db, &saved) }
      catch { finish(["id":saved.id, "state":"unconfirmed", "error":error.localizedDescription],2) }
    }
    held = open(ticketDir.appendingPathComponent("send.lock").path, O_RDWR|O_CREAT|O_NOFOLLOW|O_CLOEXEC, 0o600)
    guard held >= 0, flock(held, LOCK_EX|LOCK_NB) == 0 else { fail("Another step is already being sent.") }
  }
  defer { if held >= 0 { close(held) } }
  let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.dive")
  let trusted = AXIsProcessTrusted()
  if command == "status" && (!trusted || apps.count != 1) {
    finish(["state":apps.isEmpty ? "closed" : "unknown", "accessibility":trusted, "ready":false,
            "composer":false, "result_store":store != nil, "source":"skydive_task_title"])
  }
  guard trusted else { fail("Accessibility is off for this terminal or agent app. Turn it on in System Settings, Privacy & Security, Accessibility.") }
  guard apps.count == 1 else { fail("Open Skydive from the ChatGPT app first, with only one copy running.") }
  let app = AXUIElementCreateApplication(apps.first!.processIdentifier)
  guard let menu = get(app, "MenuBar") else { fail("Can't reach Skydive's menu.") }
  let bar = menu as! E
  func menus() -> [E] {
    kids(bar).filter { str($0, "Title") == "Session" }.flatMap { kids($0) }.flatMap { kids($0) }
  }
  func press(_ e: E) -> Bool { AXUIElementPerformAction(e, "AXPress" as CFString) == .success }
  func tree(_ e: E, _ d: Int = 0) -> [E] { [e] + (d < 9 ? kids(e).flatMap { tree($0, d + 1) } : []) }
  func nodes() -> [E] { kids(app, "Windows").flatMap { tree($0) } }
  func isComposer(_ element: E) -> Bool {
    str(element, "Role") == "AXTextArea" && str(element, "Description") == "Instructions"
  }

  func launcher() -> E? {
    let matches = kids(app, "Windows").filter { str($0, "Title") == "Skydive Launcher" }
    return matches.count == 1 ? matches[0] : nil
  }

  // Read the launcher's AX bounds. No window list or screen capture permission.
  func fieldAtLauncher() -> E? {
    guard let window = launcher(), let pos = get(window,"Position"), let size = get(window,"Size"),
      CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero
    var s = CGSize.zero
    guard AXValueGetValue(pos as! AXValue,.cgPoint,&p), AXValueGetValue(size as! AXValue,.cgSize,&s),
      s.width > 0, s.height > 0 else { return nil }
    let rect = CGRect(origin:p,size:s)
    let pid = apps[0].processIdentifier
    var hit: E?
    var owner: pid_t = 0
    guard AXUIElementCopyElementAtPosition(app, Float(rect.midX), Float(rect.midY), &hit) == .success,
      let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid,
      let input = tree(hit).first(where: isComposer),
      AXUIElementGetPid(input, &owner) == .success, owner == pid
    else { return nil }
    return input
  }

  func field() -> E? {
    nodes().first(where: isComposer) ?? fieldAtLauncher()
  }

  func submitKey() {
    for down in [true, false] {
      let ev = CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)!
      ev.flags = []
      ev.postToPid(apps[0].processIdentifier)
    }
  }
  func typeText(_ text: String) {
    let u = Array(text.utf16)
    var i = 0
    while i < u.count {
      var end = min(i + 16, u.count)
      if end < u.count && (0xD800...0xDBFF).contains(u[end - 1]) { end -= 1 }
      let part = Array(u[i..<end])
      i = end
      for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)!
        e.flags = []
        if down { e.keyboardSetUnicodeString(stringLength: part.count, unicodeString: part) }
        e.postToPid(apps[0].processIdentifier)
      }
      usleep(25000)
    }
  }
  func state() -> String {
    let ns = nodes()
    if ns.contains(where: { str($0, "Role") == "AXUnknown" && label($0) == "Working" }) {
      return "working"
    }
    guard let stop = menus().first(where: { str($0, "Title") == "Stop Skydive" }) else {
      // Newer Skydive builds drop the Stop item while the composer is hidden.
      // "hidden" only permits opening the composer. Typing still needs "idle".
      let canShow = menus().contains {
        str($0, "Title") == "Show Composer" && get($0, "Enabled") as? Bool == true
      }
      return canShow && field() == nil ? "hidden" : "unknown"
    }
    guard let enabled = get(stop, "Enabled") as? Bool else { return "unknown" }
    return enabled ? "active" : "idle"
  }
  if command == "status" {
    let status = state()
    let editor = field()
    let draft = editor.map { !str($0, "Value").isEmpty } ?? false
    let show = menus().contains { str($0,"Title") == "Show Composer" && get($0,"Enabled") as? Bool == true }
    finish(["state":status,"composer":editor != nil,"accessibility":trusted,
      "ready":store != nil && ["idle", "hidden"].contains(status) && !draft && (editor != nil || show),
      "draft":draft,"result_store":store != nil,"source":"skydive_task_title"])
  }
  guard let db = store else { throw TaskDB.invalid }
  var triedShow = false
  var triedRaise = false
  opening: for attempt in 0..<40 {
    let show = menus().first {
      str($0, "Title") == "Show Composer" && get($0, "Enabled") as? Bool == true
    }
    let bare = attempt >= 6 && !triedRaise ? launcher() : nil
    let now = state()
    switch composerStep(
      idle: now == "idle" || now == "hidden" || (triedShow && now == "unknown"),
      hasField: now == "idle" && field() != nil, canShow: show != nil,
      bareLauncher: bare.map { kids($0).isEmpty } ?? false,
      attempt: attempt, triedShow: triedShow, triedRaise: triedRaise)
    {
    case .stop: fail("Skydive is busy or not ready. Nothing was sent.")
    case .ready: break opening
    case .wait: break
    case .show:
      triedShow = true
      if let show, str(show, "Title") == "Show Composer" { _ = press(show) }
    case .raiseLauncher:
      triedRaise = true
      if let bare { AXUIElementPerformAction(bare, "AXRaise" as CFString) }
    }
    usleep(100000)
  }
  guard state() == "idle", field() != nil else {
    fail("Can't confirm that Skydive's Instructions box is open and idle. Nothing was sent. Open Control computer in Skydive, then try again.")
  }
  if triedShow || triedRaise { usleep(300000) }
  guard let input = field(), get(input, "Value") as? String == "", state() == "idle"
  else { fail("Skydive has a draft or changed state. Nothing was sent.") }
  if get(input, "Focused") as? Bool == false {
    AXUIElementSetAttributeValue(input, "AXFocused" as CFString, kCFBooleanTrue)
    for _ in 0..<10 {
      usleep(50000)
      if get(input, "Focused") as? Bool == true { break }
    }
  }
  guard let e = field(), (get(e, "Value") as? String) == "", get(e, "Focused") as? Bool == true,
    state() == "idle"
  else { fail("The Instructions box is not focused, has a draft, or Skydive is working. Nothing was sent.") }
  var (ticket, text) = try Ticket.make(args.last!, url: false, store: db)
  try ticket.save(first: true)
  typeText(text)
  usleep(200000)
  guard try TaskDB().profile == db.profile else { fail("Skydive switched accounts. Nothing was sent. Check the draft it left.") }
  guard state() == "idle", str(e, "Value").utf8.elementsEqual(text.utf8),
    get(e, "Focused") as? Bool == true else { fail("The typed text did not match, so Return was not pressed. Check the draft it left.") }
  CC.sent = ticket.id  // From here on the step may have worked, so it is never resent.
  CC.markPending(ticket.id)
  submitKey()
  do {
    try poll(db, &ticket) { rowID in
      ["idle", "hidden"].contains(state()) && (try? TaskDB().profile) == db.profile && (try? db.highWater()) == rowID
    }
  }
  catch { finish(["id":ticket.id,"state":"unconfirmed","error":error.localizedDescription],2) }
}
do { try run() } catch { fail(error.localizedDescription) }
#endif
