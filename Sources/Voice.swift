// Microphone in, text out. The recording is transcribed on this Mac by whisper.cpp and then deleted.
import AVFoundation

enum Voice {
  static var modelNote: URL { stateDir.appendingPathComponent("voice-model") }

  static func tool() -> String? {
    ((ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"])
      .map { $0 + "/whisper-cli" }.first(where: files.isExecutableFile)
  }
  static func model() -> String? {
    if let saved = try? String(contentsOf: modelNote, encoding: .utf8) { return files.isReadableFile(atPath: saved) ? saved : nil }
    let home = files.homeDirectoryForCurrentUser.path
    for dir in ["/opt/homebrew/share/whisper-cpp", "/usr/local/share/whisper-cpp", "\(home)/.cache/whisper.cpp"] {
      let found = ((try? files.contentsOfDirectory(atPath: dir)) ?? []).sorted()
        .first { $0.hasPrefix("ggml-") && $0.hasSuffix(".bin") && !$0.contains("test") }
      if let found { return dir + "/" + found }
    }
    return nil
  }
  static func saveModel(_ path: String) throws {
    let full = URL(fileURLWithPath: path).standardizedFileURL.path
    guard let h = FileHandle(forReadingAtPath: full), let magic = try h.read(upToCount: 4), magic == Data("lmgg".utf8)
    else { throw Stop("That isn't a Whisper model. It should be a file named like ggml-small.en.bin.") }
    try openState()
    try Data(full.utf8).write(to: modelNote, options: .atomic)
  }
  static func missing() -> String? {
    if tool() == nil { return "whisper-cli isn't installed. Run: brew install whisper-cpp" }
    if model() == nil { return "No Whisper model found. If yours is on an external drive, plug it in. Otherwise run: cracked voice-model PATH" }
    return nil
  }

  static func transcribe(_ audio: String) throws -> String {
    guard let bin = tool(), let model = model() else { throw Stop(missing() ?? "Voice isn't set up.") }
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: bin)
    p.arguments = ["-m", model, "-f", audio, "-l", model.contains(".en") ? "en" : "auto", "-nt", "-np", "-sns"]
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    try p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw Stop("Whisper couldn't read that audio.") }
    return Hearing.clean(String(decoding: data, as: UTF8.self))
  }

  static func sound(_ name: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
    p.arguments = ["/System/Library/Sounds/\(name).aiff"]
    if (try? p.run()) != nil { p.waitUntilExit() }
  }
  static func say(_ s: String) {
    let p = Process(), input = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    p.arguments = ["-f", "-"]
    p.standardInput = input
    guard (try? p.run()) != nil else { return }
    input.fileHandleForWriting.write(Data(s.prefix(400).utf8))
    try? input.fileHandleForWriting.close()
    p.waitUntilExit()
  }

  /// Records until the person stops talking. Returns nil if nobody said anything.
  static func listen() throws -> String? {
    let gate = DispatchSemaphore(value: 0)
    var allowed = false
    AVCaptureDevice.requestAccess(for: .audio) { allowed = $0; gate.signal() }
    gate.wait()
    guard allowed else { throw Stop("The microphone is off for this app. Turn it on in System Settings, Privacy & Security, Microphone.") }
    let url = stateDir.appendingPathComponent("voice.wav")
    try? files.removeItem(at: url)
    defer { try? files.removeItem(at: url) }
    let recorder = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
      AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false])
    recorder.isMeteringEnabled = true
    guard recorder.record() else { throw Stop("The microphone didn't start.") }
    var ear = Hearing(), last = Date()
    while true {
      usleep(50_000)
      recorder.updateMeters()
      let now = Date()
      let verdict = ear.feed(Double(recorder.averagePower(forChannel: 0)), now.timeIntervalSince(last))
      last = now
      if verdict == .listening { continue }
      recorder.stop()
      return verdict == .done ? try transcribe(url.path) : nil
    }
  }
}

/// Finds a bundle ID from a name like Calculator. Leaves real bundle IDs alone.
func bundleID(_ s: String) -> String? {
  let home = files.homeDirectoryForCurrentUser.path
  for dir in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", "\(home)/Applications"] {
    let names = (try? files.contentsOfDirectory(atPath: dir)) ?? []
    if let hit = names.first(where: { $0.lowercased() == s.lowercased() + ".app" }), let id = Bundle(path: dir + "/" + hit)?.bundleIdentifier { return id }
  }
  return Rules.validBundleID(s) ? s : nil
}

func talk(_ given: [String]) throws -> Never {
  var a = given, once = false, speak = false, file: String?
  while let i = a.firstIndex(where: { $0.hasPrefix("--") }) {
    switch a.remove(at: i) {
    case "--once": once = true
    case "--speak": speak = true
    case "--file":
      guard i < a.count else { usage("cracked talk --file AUDIO.wav") }
      file = a.remove(at: i)
    default: stop("Unknown option. Run cracked --help.")
    }
  }
  guard a.count <= 1 else { usage("cracked talk [APP] [--once] [--speak]") }
  // An agent must never open the microphone by itself.
  guard file != nil || (!json && isatty(STDIN_FILENO) == 1) else { stop("The microphone only works when a person runs cracked talk in Terminal.") }
  if let why = Voice.missing() { stop(why) }
  try openState()
  if let app = a.first { try writeLock(newLock(app, expect: "")) }
  if let why = Rules.refusal(readLock()) { stop(why) }
  let target = readLock()!.target
  var silent = 0, last: Int32 = 0
  while true {
    if let why = Rules.refusal(readLock()) { stop(why) }
    let said: String
    if let file { said = try Voice.transcribe(file) } else {
      print("\nLISTENING for \(target). Say your step, or say stop.")
      Voice.sound("Tink")
      guard let heard = try Voice.listen(), !heard.isEmpty else {
        silent += 1
        if silent >= 3 || once { finish(["state": "stopped", "error": "I didn't hear anything, so I stopped listening."], 1) }
        print("  Didn't catch that.")
        continue
      }
      Voice.sound("Pop")
      said = heard
    }
    silent = 0
    note("heard: \(said)")
    if Hearing.isStop(said) { finish(["state": "stopped_listening"]) }
    guard Rules.oneLine(said, max: 1000) else { stop("I couldn't make out any words.") }
    // Each step runs as its own go, with the same lock, limits and yes rules as typing it.
    let p = Process()
    p.executableURL = Bundle.main.executableURL
    p.arguments = ["go"] + (json ? ["--json"] : []) + (speak ? ["--speak"] : []) + ["--heard", said]
    try p.run()
    p.waitUntilExit()
    last = p.terminationStatus
    if once || file != nil { exit(last) }
  }
}
