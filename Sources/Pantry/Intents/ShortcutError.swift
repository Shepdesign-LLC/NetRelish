// ShortcutError.swift — what a NetRelish Shortcut says when it can't do what it was asked,
// in plain words (docs/voice). Shortcuts shows the message as it is.

import Foundation

public enum ShortcutError: Error, Equatable, CustomLocalizedStringResourceConvertible {
    case notAWebPage
    case noJar
    case jarGone
    case nothingOpen
    case pageDidNotLoad(String)
    case couldNotSeal
    /// The jar is canned: it takes nothing new (ADR 0043). Its name.
    case jarCanned(String)
    /// A canned jar is missing from the Pantry, so every jar is locked until it's restored.
    case pantryLocked
    /// The canned jars couldn't be checked, so every jar is locked until they can be.
    case cannedJarsUnchecked

    public var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notAWebPage: "NetRelish keeps web pages only. Use a link that starts with http or https."
        case .noJar: "There's no jar to seal into. Make one on the Shelf first."
        case .jarGone: "That jar isn't on the Shelf anymore."
        case .nothingOpen: "Nothing is open in NetRelish to seal. Open a page, or give the Shortcut a link."
        case .pageDidNotLoad(let why): "The page didn't load, so nothing was sealed. \(why)"
        case .couldNotSeal: "NetRelish couldn't seal this page."
        case .jarCanned(let name): "\(name) is canned, so nothing new can be sealed into it."
        case .pantryLocked: "A canned jar is missing from the Pantry. Jars stay locked until it's restored."
        case .cannedJarsUnchecked: "NetRelish couldn't check its canned jars. Jars stay locked until it can."
        }
    }
}
