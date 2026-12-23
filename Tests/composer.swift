func testComposer() {
  func step(_ field: Bool, _ show: Bool, _ bare: Bool, _ attempt: Int = 6,
    idle: Bool = true, shown: Bool = false, raised: Bool = false) -> ComposerStep
  {
    composerStep(idle: idle, hasField: field, canShow: show, bareLauncher: bare,
      attempt: attempt, triedShow: shown, triedRaise: raised)
  }

  precondition(step(true, true, false, idle: false) == .stop)
  precondition(step(false, false, true, idle: false) == .stop)
  precondition(step(true, true, true) == .ready)
  precondition(step(false, true, false, 0) == .show)
  precondition(step(false, true, false, shown: true) == .wait)
  precondition(step(false, false, true, 5) == .wait)
  precondition(step(false, false, true) == .raiseLauncher)
  precondition(step(false, false, true, raised: true) == .wait)
  precondition(step(false, false, false) == .wait)
  precondition(step(true, false, false, raised: true) == .ready)
}
