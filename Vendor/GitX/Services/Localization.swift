import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"

    static func systemDefault(preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        guard let first = preferredLanguages.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !first.isEmpty else {
            return .en
        }
        return first.hasPrefix("zh") ? .zhHans : .en
    }

    var id: String { rawValue }

    var isEnglish: Bool { self == .en }

    var locale: Locale {
        switch self {
        case .zhHans: return Locale(identifier: "zh_CN")
        case .en: return Locale(identifier: "en_US")
        }
    }

    var displayName: String {
        switch self {
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    var shortBadge: String {
        switch self {
        case .zhHans: return "中"
        case .en: return "EN"
        }
    }

    func t(_ zh: String, _ en: String) -> String {
        self == .en ? en : zh
    }
}

enum L10n {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var _current: AppLanguage = AppLanguage.systemDefault()

    static var current: AppLanguage {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _current
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _current = newValue
        }
    }

    static func t(_ zh: String, _ en: String) -> String {
        current.t(zh, en)
    }
}

private struct AppLanguageKey: EnvironmentKey {
    static let defaultValue: AppLanguage = AppLanguage.systemDefault()
}

extension EnvironmentValues {
    var appLanguage: AppLanguage {
        get { self[AppLanguageKey.self] }
        set { self[AppLanguageKey.self] = newValue }
    }
}
