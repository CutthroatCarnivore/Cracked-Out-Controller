// Works out when someone has finished talking, and what they said. No microphone here, so it is all tested.
import Foundation

struct Hearing {
  enum Verdict { case listening, done, nothing }
  static let longest = 30.0, giveUp = 12.0, pause = 1.4
  private var floor = -60.0, elapsed = 0.0, spoken = 0.0, quiet = 0.0

  /// Feed the loudness in dB every `dt` seconds.
  mutating func feed(_ db: Double, _ dt: Double) -> Verdict {
    elapsed += dt
    // Learn how loud the room is first, but never so high that a voice can't clear it.
    if elapsed <= 0.4 { floor = min(max(floor, db), -35); return .listening }
    if db > max(floor + 9, -48) { spoken += dt; quiet = 0 } else { quiet += dt }
    if spoken >= 0.25 { return quiet >= Self.pause || elapsed >= Self.longest ? .done : .listening }
    // A click or a bump is not speech.
    if quiet >= Self.pause { spoken = 0 }
    return elapsed >= Self.giveUp ? .nothing : .listening
  }

  /// Whisper marks noise as [BLANK_AUDIO] or (music). That is not something a person said.
  static func clean(_ raw: String) -> String {
    let text = raw.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|♪"#, with: " ", options: .regularExpression)
      .components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
      .split(separator: " ").joined(separator: " ")
    // What Whisper tends to make up when it hears silence. None of these is a step.
    return ["you", "thank you", "thanks for watching", "bye", "gracias", "okay", "so", "uh", "um"].contains(bare(text)) ? "" : text
  }
  private static func bare(_ s: String) -> String {
    s.lowercased().filter { $0.isLetter || $0 == " " }.split(separator: " ").joined(separator: " ")
  }
  static func isStop(_ said: String) -> Bool {
    let words = bare(said)
    return ["stop", "stop listening", "stop it", "thats all", "im done", "never mind", "nevermind", "cancel", "para", "ya"].contains(words)
  }
}
