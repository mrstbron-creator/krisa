import Foundation

// MARK: - След приложения

struct Leftover: Identifiable {
    let id = UUID()
    let path: String
    let bytes: Int64
    let category: String
    let isSystem: Bool
}

// MARK: - Поиск следов

enum Leftovers {

    /// Где искать. Порядок важен: сначала пользовательское, потом системное.
    private static let roots: [(path: String, category: String, system: Bool)] = [
        ("~/Library/Application Support", "Данные приложений", false),
        ("~/Library/Caches", "Кэши", false),
        ("~/Library/Preferences", "Настройки", false),
        ("~/Library/Preferences/ByHost", "Настройки", false),
        ("~/Library/Containers", "Контейнеры", false),
        ("~/Library/Group Containers", "Общие контейнеры", false),
        ("~/Library/Saved Application State", "Состояние окон", false),
        ("~/Library/Application Scripts", "Сценарии приложений", false),
        ("~/Library/HTTPStorages", "Сетевое хранилище", false),
        ("~/Library/WebKit", "Хранилище WebKit", false),
        ("~/Library/Cookies", "Cookie", false),
        ("~/Library/Logs", "Журналы", false),
        ("~/Library/LaunchAgents", "Автозапуск", false),
        ("~/Library/Services", "Службы", false),
        ("~/Library/Internet Plug-Ins", "Интернет-модули", false),
        ("~/Library/Logs/DiagnosticReports", "Отчёты о сбоях", false),
        ("~/Library/Application Support/CrashReporter", "Отчёты о сбоях", false),
        ("~/Library/Mail/Bundles", "Модули Mail", false),
        ("~/Library/Audio/Plug-Ins", "Аудиоплагины", false),
        ("/Library/Application Support", "Данные приложений", true),
        ("/Library/Caches", "Кэши", true),
        ("/Library/Preferences", "Настройки", true),
        ("/Library/LaunchAgents", "Автозапуск", true),
        ("/Library/LaunchDaemons", "Службы", true),
        ("/Library/PrivilegedHelperTools", "Вспомогательные службы", true),
        ("/Library/Audio/Plug-Ins", "Аудиоплагины", true),
        ("/Library/Internet Plug-Ins", "Интернет-модули", true),
        ("/private/var/db/receipts", "Регистрация пакетов", true),
        ("/Users/Shared", "Общие файлы", false)
    ]

    /// Слова, которые слишком общие для поиска по имени.
    private static let genericNames: Set<String> = [
        "app", "pro", "max", "lite", "mini", "plus", "hd", "free", "beta",
        "demo", "studio", "player", "helper", "update", "installer", "setup"
    ]

    static func scan(bundleID: String, name: String) -> [Leftover] {
        var found: [Leftover] = []
        var seen = Set<String>()

        for root in roots {
            let expanded = expand(root.path)
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: expanded) else { continue }

            for entry in entries {
                guard matches(entry, bundleID: bundleID, name: name) else { continue }
                let path = expanded + "/" + entry
                guard seen.insert(path).inserted else { continue }

                // Не предлагаем сам бандл приложения — его удаляет отдельный шаг.
                if path.hasSuffix(".app") && !root.path.contains("Plug-Ins") { continue }

                found.append(Leftover(
                    path: path,
                    bytes: sizeOf(path),
                    category: root.category,
                    isSystem: root.system
                ))
            }
        }

        // Spotlight: файлы, у которых в метаданных указан этот bundle id.
        if !bundleID.isEmpty, let hits = spotlight(bundleID: bundleID) {
            for path in hits where !seen.contains(path) && isLibraryPath(path) {
                seen.insert(path)
                found.append(Leftover(path: path, bytes: sizeOf(path),
                                      category: "Найдено Spotlight", isSystem: path.hasPrefix("/Library") || path.hasPrefix("/private")))
            }
        }

        return found.sorted { $0.bytes > $1.bytes }
    }

    // MARK: сопоставление

    static func matches(_ entry: String, bundleID: String, name: String) -> Bool {
        let lower = entry.lowercased()

        if !bundleID.isEmpty {
            let id = bundleID.lowercased()
            if lower == id || lower.hasPrefix(id + ".") { return true }
            // имя файла с расширением: com.foo.bar.plist
            let stem = lower.components(separatedBy: ".").dropLast().joined(separator: ".")
            if stem == id { return true }
            // группа/контейнер, где id встречается как компонент
            if lower.contains(id) { return true }
        }

        // По имени — только для достаточно длинных и не общих названий.
        let candidate = lower.trimmingCharacters(in: .whitespaces)
        guard candidate.count >= 4, !genericNames.contains(candidate) else { return false }

        let variants = [
            name.lowercased(),
            name.lowercased().replacingOccurrences(of: " ", with: ""),
            name.lowercased().replacingOccurrences(of: " ", with: "-"),
            name.lowercased().replacingOccurrences(of: " ", with: "_")
        ].filter { $0.count >= 4 }

        for variant in variants {
            if lower == variant { return true }
            if lower.hasPrefix(variant + ".") || lower.hasPrefix(variant + "-") || lower.hasPrefix(variant + "_") { return true }
            if lower.hasSuffix("." + variant) || lower.hasSuffix("-" + variant) { return true }
        }
        return false
    }

    // MARK: вспомогательное

    static func expand(_ path: String) -> String {
        path.hasPrefix("~/") ? NSHomeDirectory() + path.dropFirst(1) : path
    }

    private static func isLibraryPath(_ path: String) -> Bool {
        path.hasPrefix(NSHomeDirectory() + "/Library/")
            || path.hasPrefix("/Library/")
            || path.hasPrefix("/private/var/db/receipts/")
            || path.hasPrefix("/Users/Shared/")
    }

    private static func spotlight(bundleID: String) -> [String]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["kMDItemCFBundleIdentifier == '\(bundleID)'"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        var collected = Data()
        let lock = NSLock()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            lock.lock(); collected.append(chunk); lock.unlock()
        }

        do { try process.run() } catch { return nil }

        // Spotlight иногда не отвечает: через 4 секунды процесс снимается.
        let deadline = Date().addingTimeInterval(4)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        process.waitUntilExit()
        pipe.fileHandleForReading.readabilityHandler = nil

        guard process.terminationStatus == 0 else { return nil }

        lock.lock()
        let data = collected
        lock.unlock()

        return String(data: data, encoding: .utf8)?
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    static func sizeOf(_ path: String) -> Int64 {
        let url = URL(fileURLWithPath: path)
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            return Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        var total: Int64 = 0
        for case let item as URL in enumerator {
            let values = try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }
}
