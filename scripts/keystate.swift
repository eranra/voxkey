// VoxKey key-state helper (macOS).
//
// VoxKey sends keystrokes and reads the keyboard state through this small compiled helper,
// because Electron's global shortcuts fire only when a key goes down: "hold to talk" also
// needs the release. The helper prints one line per change:
//
//   down <name>
//   up <name>
//
// Build with:
//
//   swiftc -O scripts/keystate.swift -o bin/keystate-macos
//
// The names must match the keys in src/shortcutManager.js.
//
// Two mechanisms, because the readable state differs per key:
// - Function keys are polled from the session key state, about thirty times a second. This
//   needs no permission.
// - Right-side modifier keys (Right Option, Right Command, ...) come from an event tap: the
//   session state cannot distinguish them — a right Option press registers as the LEFT key
//   code (verified on real hardware, macOS 27). The tap carries the exact key code. It needs
//   the Input Monitoring permission for VoxKey; without it, right-modifier shortcuts do not
//   work while everything else does.
//
// The tap is active and dedicates the configured shortcut key (passed as --suppress <name>)
// to VoxKey: a function key is swallowed outright; a MODIFIER key is replaced by a copy
// without its modifier flag (swallowing it outright would corrupt the system state — see
// the callback). Either way the key does not reach other applications.

import CoreGraphics
import Foundation

setbuf(stdout, nil)
setbuf(stderr, nil)

let polledKeys: [CGKeyCode: String] = [
  96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12"
]

// The right-side modifier key codes as they appear in flagsChanged events, and the function
// key codes for keyDown/keyUp — both needed for suppression.
let tappedModifiers: [Int64: (name: String, flag: CGEventFlags)] = [
  61: ("rightoption", .maskAlternate), // kVK_RightOption
  54: ("rightcommand", .maskCommand), // kVK_RightCommand
  62: ("rightcontrol", .maskControl), // kVK_RightControl
  60: ("rightshift", .maskShift) // kVK_RightShift
]
let tappedFunctionKeys: [Int64: String] = [
  96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12"
]

// The key to swallow (empty = swallow nothing). From --suppress <name>.
var suppress = ""

var state: [String: Bool] = [:]

func setKey(_ name: String, _ down: Bool) {
  guard state[name] != down else { return }
  state[name] = down
  print((down ? "down " : "up ") + name)
}

// Marker on the replacement events we post, so the tap does not process them again.
let replacementMarker: Int64 = 0x56_4F_58_31 // "VOX1"

let tapCallback: CGEventTapCallBack = { _, eventType, event, _ in
  if event.getIntegerValueField(.eventSourceUserData) == replacementMarker {
    return Unmanaged.passUnretained(event) // our own replacement: pass it on
  }
  switch eventType {
  case .flagsChanged:
    // A suppressed modifier is not simply swallowed: every other event carries the
    // modifier flags, so a swallowed press or release corrupts the system state and
    // leaves the modifier logically stuck for everything else (observed: all later
    // typing came out as Option combinations). Instead the event is REPLACED: a marked
    // copy without the modifier flag is posted, and the original is swallowed. The
    // system state stays consistent, other applications never see the modifier press,
    // and the key is effectively dedicated to VoxKey.
    let code = event.getIntegerValueField(.keyboardEventKeycode)
    if let (name, flag) = tappedModifiers[code] {
      // The event's flags show the family state after this key changed: set means down.
      setKey(name, event.flags.contains(flag))
      if name == suppress {
        let replacement = event.copy()
        replacement?.flags.remove(flag)
        replacement?.setIntegerValueField(.eventSourceUserData, value: replacementMarker)
        if let replacement = replacement {
          replacement.post(tap: .cghidEventTap)
          return nil
        }
      }
    }
  case .keyDown, .keyUp:
    // A suppressed function key never reaches the session state, so it is also reported
    // here (the polling below cannot see it). Regular keys carry no sticky state, so
    // swallowing them is safe — unlike modifiers.
    let code = event.getIntegerValueField(.keyboardEventKeycode)
    if let name = tappedFunctionKeys[code], name == suppress {
      setKey(name, eventType == .keyDown)
      return nil
    }
  default:
    break
  }
  return Unmanaged.passUnretained(event)
}

var args = Array(CommandLine.arguments.dropFirst())
if let i = args.firstIndex(of: "--suppress"), i + 1 < args.count {
  suppress = args[i + 1].lowercased()
}

if let tap = CGEvent.tapCreate(
  tap: .cghidEventTap,
  place: .headInsertEventTap,
  options: .defaultTap,
  eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue) | CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue),
  callback: tapCallback,
  userInfo: nil
) {
  let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
  CFRunLoopAddSource(CFRunLoopGetCurrent(), source, CFRunLoopMode.commonModes)
  CGEvent.tapEnable(tap: tap, enable: true)
} else {
  FileHandle.standardError.write("keystate: no Input Monitoring permission; right-modifier keys are not detected\n".data(using: .utf8)!)
  if !suppress.isEmpty {
  }
}

// Poll the function keys on a timer, on the same run loop the tap lives on. A suppressed
// function key is reported by the tap instead (it never reaches the session state).
let poll: CFRunLoopTimerCallBack = { _, _ in
  for (code, name) in polledKeys {
    setKey(name, CGEventSource.keyState(.combinedSessionState, key: code))
  }
}
let timer = CFRunLoopTimerCreate(kCFAllocatorDefault, 0, 0.03, 0, 0, poll, nil)
CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, CFRunLoopMode.commonModes)

CFRunLoopRun()
