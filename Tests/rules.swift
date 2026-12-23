import Foundation

func testRules() {
  for t in ["Send the draft", "delete the file", "Click Buy", "Go live now", "borrar el archivo", "Log in to the site"] {
    precondition(CC.hit(CC.needsYes, t) != nil, t)
  }
  for t in ["Calculate 246 + 137", "Report the exact text on the page", "Scroll to the sender list", "Open the postcard"] {
    precondition(CC.hit(CC.needsYes, t) == nil, t)
  }
  precondition(CC.hit(CC.secrets, "Type my PASSWORD") != nil)
  precondition(CC.wrap("Press 1", target: "com.apple.calculator").contains("com.apple.calculator"))
  precondition(!CC.wrap("Press 1", target: "screen").contains("bundle"))
  precondition(CC.badLine("") && CC.badLine("a\nb") && CC.badLine(" a") && !CC.badLine("a b"))

  let now = Date()
  var lock = AppLock(target: "com.apple.calculator", expect: "x", expires: now.addingTimeInterval(60))
  precondition(CC.refusal(nil) != nil && CC.refusal(lock, now: now) == nil)
  precondition(CC.refusal(lock, now: now.addingTimeInterval(61)) != nil)
  // An unclear outcome blocks the next step until it is checked.
  for state in ["unconfirmed", "timeout", "unverified", "pending"] {
    CC.apply(state, id: "ZK123456", to: &lock)
    precondition(lock.pending == "ZK123456" && CC.refusal(lock, now: now) != nil)
  }
  CC.apply("result", id: "ZK123456", to: &lock)
  precondition(lock.pending == nil && CC.refusal(lock, now: now) == nil)
  // Two misses in a row end the lock. A success resets the count.
  CC.apply("failed", id: "ZK123456", to: &lock)
  CC.apply("frame_ready", id: "ZK123457", to: &lock)
  CC.apply("capture_failed", id: "ZK123458", to: &lock)
  precondition(CC.refusal(lock, now: now) == nil)
  CC.apply("window_unavailable", id: "ZK123459", to: &lock)
  precondition(lock.misses == 2 && CC.refusal(lock, now: now) != nil)
  print("Lock, approval, two-miss and no-resend checks passed")
}
