// The brain only gets text and only gives text back. It has no tools and never touches the Mac itself.
import Foundation

enum Brain {
  static func ask(_ kind: String, model: String?, prompt: String) throws -> String {
    switch kind {
    case "claude": return try claude(model ?? "sonnet", prompt)
    case "ollama":
      guard let model else { throw Stop("Name a model you have, like --model qwen3. Run ollama list to see them.") }
      return try ollama(model, prompt)
    default: throw Stop("The brain can be claude or ollama.")
    }
  }

  private static func claude(_ model: String, _ prompt: String) throws -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let places = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
      + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    guard let bin = places.map({ $0 + "/claude" }).first(where: FileManager.default.isExecutableFile) else {
      throw Stop("Claude Code isn't installed. Install it and sign in, or use --brain ollama.")
    }
    let p = Process(), input = Pipe(), output = Pipe()
    p.executableURL = URL(fileURLWithPath: bin)
    p.arguments = ["-p", "--model", model, "--tools", "", "--safe-mode", "--strict-mcp-config",
      "--disable-slash-commands", "--no-session-persistence", "--output-format", "json", "--system-prompt", Rules.system]
    p.currentDirectoryURL = stateDir
    p.standardInput = input
    p.standardOutput = output
    p.standardError = FileHandle.nullDevice
    try p.run()
    let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: timer)
    DispatchQueue.global().async {
      input.fileHandleForWriting.write(Data(prompt.utf8))
      try? input.fileHandleForWriting.close()
    }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    timer.cancel()
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw Stop("Claude Code did not answer. Open it once and check that you're signed in.")
    }
    let result = obj["result"] as? String ?? ""
    if obj["is_error"] as? Bool == true || p.terminationStatus != 0 { throw Stop("Claude Code said: \(result.prefix(300))") }
    return result
  }

  private static func ollama(_ model: String, _ prompt: String) throws -> String {
    var r = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/chat")!, timeoutInterval: 180)
    r.httpMethod = "POST"
    r.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "stream": false, "format": "json",
      "options": ["temperature": 0, "num_ctx": 16384],
      "messages": [["role": "system", "content": Rules.system], ["role": "user", "content": prompt]]] as [String: Any])
    let wait = DispatchSemaphore(value: 0)
    var body: Data?
    URLSession.shared.dataTask(with: r) { data, _, _ in body = data; wait.signal() }.resume()
    wait.wait()
    guard let body, let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
      throw Stop("Ollama isn't answering. Open Ollama first.")
    }
    if let e = obj["error"] as? String { throw Stop("Ollama said: \(e.prefix(300))") }
    return (obj["message"] as? [String: Any])?["content"] as? String ?? ""
  }
}
