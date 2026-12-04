import AppKit

/// The modifier keys held right now. Tools read them here, not from `NSEvent` directly, so tests can hold keys down.
enum Keys {
    nonisolated(unsafe) static var forced: NSEvent.ModifierFlags?
    static var current: NSEvent.ModifierFlags { forced ?? NSEvent.modifierFlags }
}
