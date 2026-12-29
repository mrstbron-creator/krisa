import Foundation
import Security

// MARK: - Доверие к подписи файла

enum Trust: String {
    case apple = "Apple"
    case signed = "Сторонняя, подписана"
    case unsigned = "Без доверенной подписи"

    var isApple: Bool { self == .apple }
}

enum TrustCheck {
    private static let cache = NSCache<NSString, NSString>()

    /// Классифицирует файл по коду подписи: Apple / сторонний с подписью / без доверенной подписи.
    /// Это не оценка вредоносности: самодельные и Homebrew-программы тоже часто без подписи.
    static func trust(_ path: String) -> Trust {
        guard path.hasPrefix("/") else { return .unsigned }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        // SIP-защищённые системные каталоги — всегда Apple, проверка кода не нужна.
        let protectedPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/",
                                 "/bin/", "/sbin/", "/usr/lib/"]
        if protectedPrefixes.contains(where: { resolved.hasPrefix($0) }) { return .apple }
        let date = (try? FileManager.default.attributesOfItem(atPath: resolved))?[.modificationDate] as? Date
        let key = "\(resolved)|\(date?.timeIntervalSince1970 ?? 0)" as NSString
        if let cached = cache.object(forKey: key), let value = Trust(rawValue: cached as String) {
            return value
        }
        let value = check(resolved)
        cache.setObject(value.rawValue as NSString, forKey: key)
        return value
    }

    private static func check(_ path: String) -> Trust {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code else { return .unsigned }

        func satisfies(_ requirement: String) -> Bool {
            var req: SecRequirement?
            guard SecRequirementCreateWithString(requirement as CFString, [], &req) == errSecSuccess,
                  let req else { return false }
            return SecStaticCodeCheckValidity(code, [], req) == errSecSuccess
        }

        if satisfies("anchor apple") { return .apple }
        if satisfies("anchor apple generic") { return .signed }
        return .unsigned
    }
}

// MARK: - Признаки, а не приговор

enum Suspicious {
    static let interpreterNames: Set<String> = [
        "open", "nohup", "caffeinate", "sh", "bash", "zsh", "osascript",
        "python", "python3", "Python", "perl", "ruby", "node", "env", "curl"
    ]

    static func isInterpreter(_ path: String) -> Bool {
        interpreterNames.contains((path as NSString).lastPathComponent)
    }

    /// Эвристические признаки. Это не антивирус: совпадение — повод присмотреться, а не диагноз.
    static func warnings(path: String, command: String) -> [String] {
        let text = (path + " " + command).lowercased()
        var out: [String] = []

        let miners = ["xmrig", "minerd", "cpuminer", "nbminer", "ethminer", "lolminer",
                      "stratum+", "cryptonight", "--donate-level", "nicehash"]
        if miners.contains(where: text.contains) { out.append("похоже на майнер") }

        if ["/tmp/", "/private/tmp/", "/users/shared/"].contains(where: text.contains) {
            out.append("работает из временной или общей папки")
        }
        if path.contains("/.") { out.append("в скрытой папке") }
        if ["base64", "curl ", "wget "].contains(where: text.contains) {
            out.append("скачивает или расшифровывает код")
        }
        if text.contains("launchctl load") || text.contains("launchctl bootstrap") {
            out.append("прописывает автозапуск")
        }
        return out
    }
}
