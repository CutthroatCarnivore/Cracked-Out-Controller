// Reads and works one app through macOS Accessibility. Every call goes to that app's process and nothing else.
import AppKit
import ApplicationServices

final class MacApp {
  let bundleID: String
  let pid: pid_t
  let root: AXUIElement
  private(set) var items: [Item] = []
  private var elements: [Int: AXUIElement] = [:]
  private var menuItems: [String: AXUIElement] = [:]

  init(_ bundleID: String) throws {
    self.bundleID = bundleID
    guard AXIsProcessTrusted() else {
      throw Stop("Accessibility is off for the app you run cracked from. Turn it on in System Settings, Privacy & Security, Accessibility.")
    }
    func running() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-b", bundleID]
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw Stop("Can't find or open \(bundleID) on this Mac.") }
    var app: NSRunningApplication?
    for _ in 0..<40 {
      app = running().first
      if app != nil { break }
      usleep(250_000)
    }
    guard let app else { throw Stop("\(bundleID) did not open.") }
    pid = app.processIdentifier
    root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 3)
    for _ in 0..<20 where window() == nil { usleep(250_000) }
  }

  static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var out: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &out) == .success ? out : nil
  }
  static func text(_ e: AXUIElement, _ name: String) -> String {
    switch attr(e, name) {
    case let s as String: return s
    case let a as NSAttributedString: return a.string
    case let n as NSNumber: return n.stringValue
    default: return ""
    }
  }
  static func children(_ e: AXUIElement, _ name: String = kAXChildrenAttribute) -> [AXUIElement] {
    attr(e, name) as? [AXUIElement] ?? []
  }
  static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
    guard let v = attr(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
  }
  static func settable(_ e: AXUIElement, _ name: String) -> Bool {
    var ok = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(e, name as CFString, &ok) == .success && ok.boolValue
  }
  static func label(_ e: AXUIElement) -> String {
    for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute] {
      let s = text(e, name)
      if !s.isEmpty { return s }
    }
    return element(e, kAXTitleUIElementAttribute).map { text($0, kAXValueAttribute) } ?? ""
  }

  var alive: Bool { kill(pid, 0) == 0 }
  var inFront: Bool { Self.attr(root, kAXFrontmostAttribute) as? Bool ?? false }
  func window() -> AXUIElement? {
    Self.element(root, kAXFocusedWindowAttribute) ?? Self.element(root, kAXMainWindowAttribute)
      ?? Self.children(root, kAXWindowsAttribute).first
  }

  /// Rebuilds the numbered list of what is in the app's front window.
  func look() {
    items = []
    elements = [:]
    let wanted: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXTextField",
      "AXTextArea", "AXSearchField", "AXComboBox", "AXLink", "AXSlider", "AXStaticText", "AXHeading", "AXCell", "AXRow",
      "AXDisclosureTriangle", "AXTab", "AXScrollArea", "AXMenuItem", "AXImage", "AXSwitch", "AXSecureTextField"]
    var seen = 0
    func walk(_ e: AXUIElement, _ depth: Int) {
      seen += 1
      guard items.count < 300, depth < 40, seen < 6000 else { return }
      let role = Self.text(e, kAXRoleAttribute)
      let secure = role == "AXSecureTextField" || Self.text(e, kAXSubroleAttribute) == kAXSecureTextFieldSubrole
      if wanted.contains(role), Self.attr(e, kAXEnabledAttribute) as? Bool != false {
        var label = Self.label(e)
        var value = secure ? "" : Self.text(e, kAXValueAttribute)
        if ["AXRow", "AXCell"].contains(role), label.isEmpty { label = Self.innerText(e) }
        if role == "AXStaticText", value.isEmpty { value = label; label = "" }
        let quiet = ["AXStaticText", "AXImage", "AXHeading", "AXCell"].contains(role)
        if !(quiet && label.isEmpty && value.isEmpty) {
          let id = items.count + 1
          items.append(Item(id: id, role: String(role.dropFirst(2)).lowercased(), label: label, value: value, secure: secure))
          elements[id] = e
        }
      }
      for child in Self.children(e) { walk(child, depth + 1) }
    }
    if let w = window() { walk(w, 0) }
  }
  private static func innerText(_ e: AXUIElement, _ depth: Int = 0) -> String {
    guard depth < 5 else { return "" }
    let own = text(e, kAXRoleAttribute) == "AXStaticText" ? text(e, kAXValueAttribute) : ""
    return String(([own] + children(e).prefix(12).map { innerText($0, depth + 1) }).filter { !$0.isEmpty }.joined(separator: " ").prefix(200))
  }

  /// Enabled menu items, one line per menu. The Apple menu is left out on purpose.
  func menus() -> String {
    menuItems = [:]
    guard let bar = Self.element(root, kAXMenuBarAttribute) else { return "" }
    return Self.children(bar).dropFirst().prefix(14).compactMap { top in
      let name = Self.text(top, kAXTitleAttribute)
      let names = Self.children(top).flatMap { Self.children($0) }.prefix(40).compactMap { e -> String? in
        let t = Self.text(e, kAXTitleAttribute)
        guard !t.isEmpty, Self.attr(e, kAXEnabledAttribute) as? Bool == true, Self.children(e).isEmpty else { return nil }
        menuItems["\(name) > \(t)"] = e
        return t
      }
      return names.isEmpty ? nil : "\(name): \(names.joined(separator: ", "))"
    }.joined(separator: "\n")
  }

  /// Runs one action. Returns nil when it worked, or what went wrong.
  func perform(_ a: Action) -> String? {
    func press(_ e: AXUIElement) -> String? {
      let r = AXUIElementPerformAction(e, kAXPressAction as CFString)
      if r == .success || r == .cannotComplete { return nil }  // cannotComplete: a dialog opened while pressing
      if Self.settable(e, kAXSelectedAttribute),
        AXUIElementSetAttributeValue(e, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success { return nil }
      return "the app did not take the click"
    }
    if a.action == "menu" {
      guard let e = menuItems[(a.menu ?? []).joined(separator: " > ")] else { return "no such menu item is available" }
      return press(e)
    }
    if a.action == "key" { return key(a.keys ?? "") }
    guard let id = a.id, let e = elements[id], let item = items.first(where: { $0.id == id }) else { return "that item is gone" }
    // The window can change under us. Only touch an item that is still what the list said it was.
    guard Self.text(e, kAXRoleAttribute).dropFirst(2).lowercased() == item.role,
      ["row", "cell", "statictext"].contains(item.role) || Self.label(e) == item.label
    else { return "that item changed, look again" }
    switch a.action {
    case "press": return press(e)
    case "scrolldown", "scrollup":
      let name = a.action == "scrolldown" ? "AXScrollDownByPage" : "AXScrollUpByPage"
      return AXUIElementPerformAction(e, name as CFString) == .success ? nil : "it does not scroll"
    case "type", "append", "replace":
      let new = a.text ?? ""
      AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue)
      usleep(120_000)
      let old = Self.text(e, kAXValueAttribute)
      if a.action == "append" {
        var end = CFRange(location: old.utf16.count, length: 0)
        guard let range = AXValueCreate(.cfRange, &end),
          AXUIElementSetAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, range) == .success
        else { return "can't move to the end of that field" }
      }
      if a.action != "replace", !old.isEmpty {
        guard Self.settable(e, kAXSelectedTextAttribute),
          AXUIElementSetAttributeValue(e, kAXSelectedTextAttribute as CFString, new as CFString) == .success
        else { return "the field did not take the text" }
      } else {
        guard Self.settable(e, kAXValueAttribute),
          AXUIElementSetAttributeValue(e, kAXValueAttribute as CFString, new as CFString) == .success
        else { return "the field did not take the text" }
      }
      usleep(150_000)
      return Rules.plain(Self.text(e, kAXValueAttribute)).contains(Rules.plain(new)) ? nil : "the text did not show up in the field"
    default: return "unknown action"
    }
  }

  private static let codes: [String: CGKeyCode] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8,
    "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37,
    "j": 38, "k": 40, "n": 45, "m": 46, "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53,
    "left": 123, "right": 124, "down": 125, "up": 126, "pageup": 116, "pagedown": 121, "home": 115, "end": 119]
  private func key(_ combo: String) -> String? {
    var parts = combo.lowercased().split(separator: "+").map(String.init)
    guard let last = parts.popLast(), let code = Self.codes[last] else { return "unknown key" }
    var flags: CGEventFlags = []
    for p in parts {
      switch p {
      case "cmd": flags.insert(.maskCommand)
      case "shift": flags.insert(.maskShift)
      case "option", "alt": flags.insert(.maskAlternate)
      case "ctrl": flags.insert(.maskControl)
      default: return "unknown key"
      }
    }
    for down in [true, false] {
      guard let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return "the key did not go through" }
      e.flags = flags
      e.postToPid(pid)
    }
    return nil
  }

  /// Saves a picture of the app's front window only. Returns nil if macOS doesn't allow it.
  func picture(to url: URL) -> Bool {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    guard CGPreflightScreenCaptureAccess(),
      let w = all.first(where: { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 }),
      let number = w[kCGWindowNumber as String] as? Int
    else { return false }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-o", "-l\(number)", url.path]
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path)
  }
}
