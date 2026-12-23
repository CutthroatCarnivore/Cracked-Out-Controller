// Cutthroat Carnivore's Cracked Out Controller
// Copyright (c) 2026 Cutthroat Carnivore. MIT License.
import Foundation

let version = "1.0.0-beta.3"
struct Stop: LocalizedError {
  let errorDescription: String?
  init(_ s: String) { errorDescription = s }
}
let files = FileManager.default
let stateDir = ProcessInfo.processInfo.environment["CRACKED_STATE_DIR"].map { URL(fileURLWithPath: $0) }
  ?? files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CrackedOutController")
let lockFile = stateDir.appendingPathComponent("lock-v2.json")
let logFile = stateDir.appendingPathComponent("log.jsonl")

let help = """
  CUTTHROAT CARNIVORE'S CRACKED OUT CONTROLLER \(version)
  One app. One step. One picture. Open source, no Skydive needed.

    cracked status                             Check that everything is ready
    cracked lock APP --expect 'text'           Lock one app by name or bundle ID for \(Rules.lockMinutes) minutes.
                                               The text should be on screen when the step worked
    cracked look                               Show exactly what the brain would see
    cracked go 'step'                          Do one step in the locked app
        --dry-run                              Show the first moves without doing them
        --allow 'press button "Send"'          Say yes to one exact move ahead of time
        --brain claude|ollama  --model NAME    Pick the brain. Default is claude
        --speak                                Say the answer out loud
    cracked talk APP                           Say your steps instead of typing them
        --once  --speak                        Stop after one step. Say answers out loud
    cracked voice-model PATH                   Pick the Whisper model file for talk
    cracked log                                Last 20 steps
    cracked unlock                             Done. Drop the lock

  Example
    cracked lock Calculator --expect 383
    cracked go 'Calculate 246 + 137'

  Add --json for JSON. Piped output is always JSON. Stop it any time with Control-C or by switching apps.
  """

var args = Array(CommandLine.arguments.dropFirst())
var json = isatty(STDOUT_FILENO) == 0
if let i = args.firstIndex(of: "--json") { args.remove(at: i); json = true }

func finish(_ o: [String: Any], _ code: Int32 = 0) -> Never {
  if json {
    print(String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self))
  } else if let t = o["show"] as? String {
    print(t)
  } else {
    print((o["state"] as? String ?? "stopped").replacingOccurrences(of: "_", with: " ").uppercased())
    let first = ["error", "answer", "picture", "move"]
    for key in first + o.keys.filter({ !first.contains($0) && $0 != "state" }).sorted() {
      guard let v = o[key] else { continue }
      if let list = v as? [String] { print("  \(key):"); list.forEach { print("    \($0)") } }
      else if let b = v as? Bool { print("  \(key): \(b ? "yes" : "no")") }
      else { print("  \(key): \(v)") }
    }
  }
  exit(code)
}
func stop(_ s: String) -> Never { finish(["state": "stopped", "error": s], 1) }
func note(_ s: String) { if !json { print("  \(s)") } }

func openState() throws {
  umask(0o077)
  try files.createDirectory(at: stateDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
}
func readLock() -> AppLock? {
  guard let d = try? Data(contentsOf: lockFile) else { return nil }
  guard let lock = try? JSONDecoder().decode(AppLock.self, from: d) else { stop("The lock file is damaged. Run cracked unlock, then lock again.") }
  return lock
}
func writeLock(_ lock: AppLock) throws { try JSONEncoder().encode(lock).write(to: lockFile, options: .atomic) }
func writeLog(_ id: String, _ target: String, _ state: String, _ moves: Int) {
  // Never the step, the typed text or anything from the window.
  guard var d = try? JSONSerialization.data(withJSONObject: ["at": Date().timeIntervalSince1970, "id": id, "target": target,
    "state": state, "moves": moves] as [String: Any], options: .sortedKeys) else { return }
  d.append(10)
  let fd = open(logFile.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
  guard fd >= 0 else { return }
  _ = d.withUnsafeBytes { write(fd, $0.baseAddress, d.count) }
  close(fd)
}

func newLock(_ app: String, expect: String) throws -> AppLock {
  guard let target = bundleID(app) else { throw Stop("Can't find an app called \(app).") }
  guard !Rules.isOffLimits(target) else { throw Stop("Password apps, terminals and System Settings are off limits.") }
  return AppLock(target: target, expect: expect, expires: Date().addingTimeInterval(Double(Rules.lockMinutes) * 60))
}

func go(_ task: String, brain: String, model: String?, allow: Set<String>, dry: Bool, speak: Bool, heard: Bool) throws -> Never {
  try openState()
  let held = open(stateDir.appendingPathComponent("run.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
  guard held >= 0, flock(held, LOCK_EX | LOCK_NB) == 0 else { stop("Another step is already running.") }
  if let why = Rules.refusal(readLock()) { stop(why) }
  var lock = readLock()!
  let app = try MacApp(lock.target)
  let id = String(UUID().uuidString.prefix(8))
  let began = Date()
  var did: [String] = [], history: [String] = [], misses = 0, count = 0

  func end(_ state: String, _ extra: [String: Any], _ code: Int32, miss: Bool) -> Never {
    lock.misses = miss ? lock.misses + 1 : (code == 0 ? 0 : lock.misses)
    try? writeLock(lock)
    writeLog(id, lock.target, state, count)
    var o: [String: Any] = ["state": state, "id": id, "target": lock.target, "moves": did]
    if count > 0 {
      let shot = stateDir.appendingPathComponent(id + ".png")
      if app.alive, app.picture(to: shot) { o["picture"] = shot.path }
      else { o["note"] = "No picture. To get one, turn on Screen Recording for the app you run cracked from." }
    }
    if heard { o["heard"] = task }
    if speak {
      let words = [extra["answer"], extra["error"]].compactMap { $0 as? String }.first ?? state
      Voice.say(state == "unverified" ? "I couldn't confirm it. " + words : words)
    }
    finish(o.merging(extra) { $1 }, code)
  }

  for _ in 0..<Rules.maxTurns {
    guard app.alive else { end("stopped", ["error": "The app closed."], 2, miss: true) }
    guard Date().timeIntervalSince(began) < Rules.maxSeconds else { end("stopped", ["error": "Took too long."], 2, miss: true) }
    // A closing sheet or a new window can leave a short gap.
    for _ in 0..<8 {
      app.look()
      if !app.items.isEmpty { break }
      usleep(400_000)
    }
    let menus = app.menus()
    guard !app.items.isEmpty else { end("stopped", ["error": "This app doesn't show its window to Accessibility, or has no window open."], 2, miss: true) }
    let prompt = Rules.prompt(task: task, expect: lock.expect, history: history, window: Rules.listing(app.items), menus: menus)
    guard let plan = Rules.parse(try Brain.ask(brain, model: model, prompt: prompt)) else {
      misses += 1
      if misses >= Rules.maxMisses { end("stopped", ["error": "The brain gave two answers that made no sense."], 2, miss: true) }
      history.append("(your last reply was not valid JSON)")
      continue
    }
    if dry {
      finish(["state": "dry_run", "target": lock.target, "moves": plan.map { a in
        ["done", "fail"].contains(a.action) ? "\(a.action): \(a.text ?? "")"
          : Rules.describe(a, app.items) + (Rules.forbidden(a, app.items) != nil ? "  (refused)" : Rules.needsYes(a, app.items) ? "  (needs a yes)" : "")
      }])
    }
    turn: for a in plan {
      if a.action == "done" {
        // With no expected text there is nothing to check against, so never call it done.
        if lock.expect.isEmpty { end("finished", ["answer": a.text ?? "", "checked": false], 0, miss: false) }
        // Don't take the brain's word for it.
        let seen = Rules.visible(lock.expect, in: app.items)
        end(seen ? "done" : "unverified", ["answer": a.text ?? "", "expected": lock.expect, "expected_text_on_screen": seen], seen ? 0 : 2, miss: !seen)
      }
      if a.action == "fail" { end("failed", ["error": a.text ?? "The brain gave up."], 2, miss: true) }
      let words = Rules.describe(a, app.items)
      if let i = app.items.first(where: { $0.id == a.id }), let why = Rules.mismatch(a, i) {
        misses += 1
        history.append("(refused, nothing was clicked: \(why))")
        if misses > Rules.maxMisses { end("stopped", ["error": "The brain kept mixing up items."], 2, miss: true) }
        break turn
      }
      if let why = Rules.forbidden(a, app.items) { end("stopped", ["error": why, "move": words], 2, miss: true) }
      if Rules.needsYes(a, app.items), !allow.contains(words) {
        guard !json, isatty(STDIN_FILENO) == 1 else {
          end("needs_yes", ["move": words, "error": "This move needs a yes from the person first. It was not done. After they say yes, run the step again with --allow and the exact move."], 3, miss: false)
        }
        if speak { Voice.say("I need a yes in Terminal first.") }
        print("NEEDS A YES\n  app: \(lock.target)\n  move: \(words)\nType GO to do it: ", terminator: "")
        fflush(stdout)
        guard readLine() == "GO" else { end("stopped", ["error": "You said no. That move was not done.", "move": words], 2, miss: false) }
        // Typing GO put the terminal in front, so bring the app back.
        AXFront.raise(app)
      }
      guard app.inFront else { end("stopped", ["error": "The app isn't in front anymore, so I stopped."], 2, miss: false) }
      count += 1
      let problem = app.perform(a)
      let line = problem.map { "\(words): did not work, \($0)" } ?? words
      did.append(line)
      history.append(line)
      note(line)
      if count >= Rules.maxActions { end("stopped", ["error": "Hit the limit of \(Rules.maxActions) moves."], 2, miss: true) }
      if problem != nil {
        misses += 1
        if misses >= Rules.maxMisses { end("stopped", ["error": "Two moves didn't work."], 2, miss: true) }
        break turn
      }
      usleep(120_000)
    }
    usleep(400_000)
  }
  end("stopped", ["error": "Ran out of turns."], 2, miss: true)
}

let name = args.isEmpty ? "help" : args.removeFirst()
func usage(_ s: String) -> Never { stop("Usage: \(s)") }
do {
  switch name {
  case "help", "--help", "-h": finish(["show": help])
  case "version", "--version": finish(["state": "version", "version": version])
  case "status":
    guard args.isEmpty else { usage("cracked status") }
    let trusted = AXFront.trusted, lock = readLock()
    var o: [String: Any] = ["state": trusted ? "ready" : "not_ready", "accessibility": trusted, "pictures": AXFront.canPicture,
      "claude": AXFront.hasClaude, "voice": Voice.missing() ?? "ready"]
    if let lock { o["locked"] = lock.target; o["lock_ok"] = Rules.refusal(lock) == nil }
    finish(o, trusted ? 0 : 1)
  case "lock":
    guard args.count == 3, args[1] == "--expect", !args[0].hasPrefix("-"), Rules.oneLine(args[2], max: 200)
    else { usage("cracked lock APP --expect 'text that should be on screen'") }
    let lock = try newLock(args[0], expect: args[2])
    try openState()
    try writeLock(lock)
    finish(["state": "locked", "target": lock.target, "expected": args[2], "minutes": Rules.lockMinutes])
  case "unlock":
    guard args.isEmpty else { usage("cracked unlock") }
    if files.fileExists(atPath: lockFile.path) { try files.removeItem(at: lockFile) }
    finish(["state": "unlocked"])
  case "look":
    guard args.isEmpty else { usage("cracked look") }
    if let why = Rules.refusal(readLock()) { stop(why) }
    let app = try MacApp(readLock()!.target)
    app.look()
    finish(["state": "look", "show": Rules.listing(app.items) + "\nMENUS\n" + app.menus()])
  case "log":
    guard args.isEmpty else { usage("cracked log") }
    let rows = ((try? String(contentsOf: logFile, encoding: .utf8)) ?? "").split(separator: "\n").suffix(20)
      .compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "MM/dd/yyyy hh:mm a"
    finish(["steps": rows, "show": rows.isEmpty ? "No steps yet." : rows.map {
      "\(f.string(from: Date(timeIntervalSince1970: $0["at"] as? Double ?? 0)))  \($0["id"] ?? "")  \($0["state"] ?? "")  \($0["target"] ?? "")"
    }.joined(separator: "\n")])
  case "go":
    var brain = "claude", model: String?, allow: Set<String> = [], dry = false, speak = false, heard = false
    while let flag = args.first, flag.hasPrefix("--") {
      args.removeFirst()
      if flag == "--dry-run" { dry = true; continue }
      if flag == "--speak" { speak = true; continue }
      if flag == "--heard" { heard = true; break }  // what follows is speech, never options
      guard ["--allow", "--brain", "--model"].contains(flag) else { stop("Unknown option \(flag).") }
      guard !args.isEmpty else { usage("cracked go \(flag) VALUE 'step'") }
      let v = args.removeFirst()
      switch flag {
      case "--allow": allow.insert(v)
      case "--brain": brain = v
      default:
        guard !v.hasPrefix("-") else { stop("That is not a model name.") }
        model = v
      }
    }
    guard args.count == 1, Rules.oneLine(args[0], max: 1000) else { usage("cracked go 'one step on one line'") }
    if Rules.hit(Rules.secrets, args[0]) != nil { stop("That step mentions a password, code or card. Do that part yourself.") }
    try go(args[0], brain: brain, model: model, allow: allow, dry: dry, speak: speak, heard: heard)
  case "talk": try talk(args)
  case "voice-model":
    guard args.count == 1 else { usage("cracked voice-model PATH") }
    try Voice.saveModel(args[0])
    finish(["state": "saved", "model": args[0]])
  default: stop("Unknown command. Run cracked --help.")
  }
} catch { stop(error.localizedDescription) }
