import AppKit

enum AXFront {
  static var trusted: Bool { AXIsProcessTrusted() }
  static var canPicture: Bool { CGPreflightScreenCaptureAccess() }
  static var hasClaude: Bool {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return ((ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
      + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"])
      .contains { FileManager.default.isExecutableFile(atPath: $0 + "/claude") }
  }
  static func raise(_ app: MacApp) {
    AXUIElementSetAttributeValue(app.root, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    for _ in 0..<10 where !app.inFront { usleep(100_000) }
  }
}
