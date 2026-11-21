//
//  AppLanguage.swift
//  Prompto
//
//  In-app language override (System / English / Italiano), applied on relaunch.
//

import AppKit

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case italian = "it"

    var id: String { rawValue }

    private static let storageKey = "appLanguage"
    private static let appleLanguagesKey = "AppleLanguages"

    /// Language names stay in their own language so people can always find theirs.
    var label: String {
        switch self {
        case .system:  return String(localized: "System")
        case .english: return "English"
        case .italian: return "Italiano"
        }
    }

    static var current: AppLanguage {
        let stored = UserDefaults.standard.string(forKey: storageKey) ?? ""
        return AppLanguage(rawValue: stored) ?? .system
    }

    /// Persists the choice; takes effect the next time the app launches.
    func apply() {
        let defaults = UserDefaults.standard
        defaults.set(rawValue, forKey: Self.storageKey)
        if self == .system {
            defaults.removeObject(forKey: Self.appleLanguagesKey)
        } else {
            defaults.set([rawValue], forKey: Self.appleLanguagesKey)
        }
    }

    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                if let error {
                    NSAlert(error: error).runModal()
                    return
                }
                NSApp.terminate(nil)
            }
        }
    }
}
