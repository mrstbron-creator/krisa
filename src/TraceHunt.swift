import Foundation

// MARK: - Запрос

/// Что искать. Отправная точка — строка (имя или bundle id), а не установленное приложение.
struct TraceQuery {
    var raw: String = ""
    var bundleID: String = ""
    var aliases: [String] = []
    var includeHistory = false
    var scanVolumes = true
    var scanInstallers = true

    var displayName: String {
        if !raw.isEmpty { return raw }
        if !bundleID.isEmpty { return bundleID }
        return aliases.first ?? "?"
    }
}

// MARK: - Находка

struct TraceHit: Codable {
    let path: String
    let kind: String
    let source: String
    let confidence: Int
    let bytes: Int64
    let isSystem: Bool
    let action: String
    let note: String?
}

struct HuntReport: Codable {
    let query: String
    let bundleID: String
    let hits: [TraceHit]
    let totalBytes: Int64
    let byKind: [String: Int]
}

// MARK: - Матчер

/// Сопоставление имени файла с запросом. Возвращает уверенность 0…100.
struct TraceMatcher {
    let id: String
    let leaf: String
    let vendor: String
    let names: [String]

    static let generic: Set<String> = [
        "app", "pro", "max", "lite", "mini", "plus", "hd", "free", "beta",
        "demo", "studio", "player", "helper", "update", "installer", "setup",
        "uninstall", "uninstaller", "daemon", "agent", "service", "support"
    ]

    init(query: TraceQuery) {
        let normalizedID = TraceMatcher.normalize(query.bundleID)
        id = normalizedID
        let parts = normalizedID.split(separator: ".").map(String.init)
        leaf = parts.last ?? ""
        vendor = parts.count >= 2 ? parts[parts.count - 2] : ""

        var collected = Set<String>()
        func add(_ value: String) {
            let n = TraceMatcher.normalize(value)
            if n.count >= 4, !TraceMatcher.generic.contains(n) { collected.insert(n) }
        }
        add(query.raw)
        for alias in query.aliases { add(alias) }
        names = Array(collected)
    }

    static func normalize(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func compact(_ value: String) -> String {
        normalize(value).replacingOccurrences(of: " ", with: "")
    }

    /// Варианты написания имени: с пробелами, без, через дефис/подчёркивание,
    /// без хвостов вида « copy», « 2», «-backup-…», версии.
    static func variants(_ name: String) -> [String] {
        var base = name
        for tail in [" copy", " backup", " (1)", " (2)", " 2", " 3"] where base.hasSuffix(tail) {
            base = String(base.dropLast(tail.count))
        }
        base = base.replacingOccurrences(of: #"\s+v?\d+(\.\d+)*$"#, with: "",
                                        options: .regularExpression)
        let forms = [
            base,
            base.replacingOccurrences(of: " ", with: ""),
            base.replacingOccurrences(of: " ", with: "-"),
            base.replacingOccurrences(of: " ", with: "_")
        ]
        return Array(Set(forms.map { normalize($0) }.filter { $0.count >= 4 }))
    }

    func confidence(_ entry: String) -> Int {
        let e = Self.normalize(entry)
        guard !e.isEmpty else { return 0 }
        var best = 0

        if !id.isEmpty {
            if e == id { best = max(best, 100) }
            if e.hasPrefix(id + ".") { best = max(best, 98) }
            if e.contains("." + id) { best = max(best, 92) }
            let stem = Self.normalize((entry as NSString).deletingPathExtension)
            if stem == id { best = max(best, 95) }
        }

        if leaf.count >= 5 {
            if e == leaf { best = max(best, 86) }
            if e.hasPrefix(leaf + ".") || e.hasPrefix(leaf + "-") || e.hasPrefix(leaf + "_") {
                best = max(best, 83)
            }
            if e.hasSuffix("." + leaf) || e.hasSuffix("-" + leaf) || e.hasSuffix("_" + leaf) {
                best = max(best, 80)
            }
        }

        for name in names {
            for variant in Self.variants(name) {
                if e == variant { best = max(best, 80) }
                if e.hasPrefix(variant + ".") || e.hasPrefix(variant + "-")
                    || e.hasPrefix(variant + "_") || e.hasPrefix(variant + " ") {
                    best = max(best, 73)
                }
                if e.hasSuffix("." + variant) || e.hasSuffix("-" + variant)
                    || e.hasSuffix(" " + variant) {
                    best = max(best, 70)
                }
                if variant.count >= 6 && e.contains(variant) { best = max(best, 50) }
            }
        }

        if best > 0 && best < 60 && Self.generic.contains(e) { return 0 }
        return best
    }

    /// Вендорский каталог: «Ample Sound» для com.amplesound.… — стоит заглянуть внутрь.
    func isVendorFolder(_ entry: String) -> Bool {
        guard vendor.count >= 4 else { return false }
        let compactEntry = Self.compact(entry)
        return compactEntry == vendor || compactEntry.hasPrefix(vendor)
            || compactEntry.contains(vendor)
    }
}

// MARK: - Поиск

enum Hunter {
    // MARK: Корни

    private static let userRoots: [(String, String)] = [
        ("~/Library/Application Support", "Данные приложений"),
        ("~/Library/Caches", "Кэши"),
        ("~/Library/Preferences", "Настройки"),
        ("~/Library/Preferences/ByHost", "Настройки"),
        ("~/Library/Containers", "Контейнеры"),
        ("~/Library/Group Containers", "Общие контейнеры"),
        ("~/Library/Saved Application State", "Состояние окон"),
        ("~/Library/Application Scripts", "Сценарии приложений"),
        ("~/Library/HTTPStorages", "Сетевое хранилище"),
        ("~/Library/WebKit", "Хранилище WebKit"),
        ("~/Library/Cookies", "Cookie"),
        ("~/Library/Logs", "Журналы"),
        ("~/Library/Logs/DiagnosticReports", "Отчёты о сбоях"),
        ("~/Library/Application Support/CrashReporter", "Отчёты о сбоях"),
        ("~/Library/LaunchAgents", "Автозапуск"),
        ("~/Library/Services", "Службы"),
        ("~/Library/Internet Plug-Ins", "Интернет-модули"),
        ("~/Library/Mail/Bundles", "Модули Mail"),
        ("~/Library/Audio/Plug-Ins", "Аудиоплагины"),
        ("~/Library/QuickLook", "Модули QuickLook"),
        ("~/Library/PreferencePanes", "Панели настроек"),
        ("~/Library/Screen Savers", "Экранные заставки"),
        ("~/Library/Input Methods", "Методы ввода"),
        ("~/Library/Spotlight", "Модули Spotlight"),
        ("~/Library/ColorPickers", "Палитры"),
        ("~/Library/Workflows", "Рабочие процессы"),
        ("~/Library/Address Book Plug-Ins", "Модули Контактов"),
        ("~/Library/Accessibility", "Специальные возможности"),
        ("~/Library/Autosave Information", "Автосохранение"),
        ("~/Library/SyncedPreferences", "Синхронизированные настройки"),
        ("~/.config", "Конфигурация"),
        ("~/.cache", "Кэш"),
        ("~/.local/share", "Данные"),
        ("~/.local/bin", "Исполняемые файлы")
    ]

    private static let systemRoots: [(String, String)] = [
        ("/Library/Application Support", "Данные приложений"),
        ("/Library/Caches", "Кэши"),
        ("/Library/Preferences", "Настройки"),
        ("/Library/LaunchAgents", "Автозапуск"),
        ("/Library/LaunchDaemons", "Службы"),
        ("/Library/PrivilegedHelperTools", "Вспомогательные службы"),
        ("/Library/Audio/Plug-Ins", "Аудиоплагины"),
        ("/Library/Internet Plug-Ins", "Интернет-модули"),
        ("/Library/Receipts", "Регистрация пакетов"),
        ("/private/var/db/receipts", "Регистрация пакетов"),
        ("/Users/Shared", "Общие файлы")
    ]

    /// Копии, бэкапы и «мусорные» имена — то, чего нет в обычном деинсталляторе.
    private static let copyRoots: [(String, String)] = [
        ("~/Desktop", "Копия на рабочем столе"),
        ("~/Documents", "Копия в документах"),
        ("~/Downloads", "Копия в загрузках"),
        ("~/Library/Mobile Documents", "Копия в iCloud Drive")
    ]

    private static let historyFiles = ["~/.zsh_history", "~/.bash_history"]
    private static let historyGlobs = ["~/.zsh_sessions/*.history"]
    private static let finderMetaRoots = ["~/Desktop", "~/Documents", "~/Downloads", "/Users/Shared"]

    // MARK: Публичный вход

    static func scan(_ query: TraceQuery) -> HuntReport {
        let matcher = TraceMatcher(query: query)
        var hits: [TraceHit] = []
        var seen = Set<String>()

        func add(_ path: String, kind: String, source: String, confidence: Int,
                 bytes: Int64? = nil, isSystem: Bool, action: String, note: String? = nil) {
            let key = path + "|" + kind
            guard seen.insert(key).inserted else { return }
            hits.append(TraceHit(path: path, kind: kind, source: source,
                                 confidence: confidence,
                                 bytes: bytes ?? byteSize(path),
                                 isSystem: isSystem, action: action, note: note))
        }

        scanFileRoots(matcher, into: add)
        scanCopies(matcher, into: add)
        scanDarwinCache(matcher, into: add)
        scanRegistrations(matcher, into: add)
        if query.includeHistory {
            scanHistory(matcher, into: add)
            scanFinderMeta(matcher, into: add)
        }
        scanQuarantine(matcher, into: add)
        scanKeychain(matcher, into: add)
        scanProcesses(matcher, into: add)
        if query.scanVolumes || query.scanInstallers {
            scanVolumes(matcher, query: query, into: add)
        }

        hits.sort { lhs, rhs in
            if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }
            return lhs.bytes > rhs.bytes
        }

        var byKind: [String: Int] = [:]
        for hit in hits { byKind[hit.kind, default: 0] += 1 }

        return HuntReport(query: query.displayName, bundleID: query.bundleID,
                          hits: hits, totalBytes: hits.reduce(0) { $0 + $1.bytes },
                          byKind: byKind)
    }

    // MARK: Файлы

    private static func scanFileRoots(_ matcher: TraceMatcher, into add: Add) {
        for (raw, _) in userRoots + systemRoots {
            let root = expand(raw)
            let isSystem = raw.hasPrefix("/Library") || raw.hasPrefix("/private")
            for entry in entries(root) {
                let path = root + "/" + entry
                let score = max(matcher.confidence(entry), bundleConfidence(path, matcher))
                if score >= 60 {
                    add(path, "file", raw, score, nil, isSystem, "trash", nil)
                } else if isApplicationSupport(root), isDirectory(path),
                          matcher.isVendorFolder(entry) {
                    // Вендорский каталог: заглядываем внутрь, но помечаем как «проверить».
                    for child in entries(path) {
                        let childScore = matcher.confidence(child)
                        guard childScore >= 60 else { continue }
                        add(path + "/" + child, "file", raw, min(childScore, 65), nil, isSystem,
                            "report-only", "внутри вендорского каталога")
                    }
                }
            }
        }
    }

    private static func scanCopies(_ matcher: TraceMatcher, into add: Add) {
        for (raw, category) in copyRoots {
            let root = expand(raw)
            for entry in entries(root) {
                let path = root + "/" + entry
                let score = max(matcher.confidence(entry), bundleConfidence(path, matcher))
                guard score >= 60 else { continue }
                add(path, "copy", category, score, nil, false, "trash", nil)
            }
        }
    }

    private static func scanDarwinCache(_ matcher: TraceMatcher, into add: Add) {
        guard let root = darwinCacheRoot() else { return }
        for entry in entries(root) {
            let score = matcher.confidence(entry)
            guard score >= 60 else { continue }
            add(root + "/" + entry, "cache", "darwin-cache", score, nil, false, "permanent", nil)
        }
    }

    // MARK: Регистрации

    private static func scanRegistrations(_ matcher: TraceMatcher, into add: Add) {
        // LaunchServices
        for record in launchServices() {
            let score = max(matcher.confidence(record.identifier),
                            matcher.confidence(record.bundleID),
                            matcher.confidence(URL(fileURLWithPath: record.path).lastPathComponent))
            guard score >= 60 || matcher.id == TraceMatcher.normalize(record.identifier) else { continue }
            let exists = FileManager.default.fileExists(atPath: record.path)
            add(record.path, "registration", "lsregister", max(score, 90), 0, false, "unregister",
                exists ? nil : "запись без файла: путь уже удалён")
        }

        // Пакетные receipts
        for pkg in runLines("/usr/sbin/pkgutil", ["--pkgs"]) {
            let score = max(matcher.confidence(pkg), matcher.confidence(pkg.replacingOccurrences(of: "com.", with: "")))
            guard score >= 70 || TraceMatcher.normalize(pkg) == matcher.id else { continue }
            let plist = "/var/db/receipts/\(pkg).plist"
            add(FileManager.default.fileExists(atPath: plist) ? plist : "pkgutil:\(pkg)",
                "receipt", "pkgutil", max(score, 85), 0, true, "forget", "пакет \(pkg)")
        }

        // launchd
        for directory in ["~/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            let root = expand(directory)
            for entry in entries(root) where entry.hasSuffix(".plist") {
                let path = root + "/" + entry
                var score = matcher.confidence(entry)
                if score < 60, let text = try? String(contentsOfFile: path, encoding: .utf8) {
                    for needle in needles(matcher) where text.localizedCaseInsensitiveContains(needle) {
                        score = max(score, 65)
                        break
                    }
                }
                guard score >= 60 else { continue }
                add(path, "launch-agent", directory, score, nil,
                    directory.hasPrefix("/Library"), "unload", nil)
            }
        }
    }

    // MARK: История и Finder

    private static func scanHistory(_ matcher: TraceMatcher, into add: Add) {
        var files = historyFiles.map(expand)
        for pattern in historyGlobs {
            let expanded = expand(pattern)
            let dir = (expanded as NSString).deletingLastPathComponent
            let mask = (expanded as NSString).lastPathComponent
            for entry in entries(dir) where matchesGlob(entry, mask) {
                files.append(dir + "/" + entry)
            }
        }
        for path in files {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? Int, size > 0, size < 20_000_000,
                  let data = FileManager.default.contents(atPath: path) else { continue }
            let text = String(decoding: data, as: UTF8.self)
            let lines = text.components(separatedBy: "\n")
            let count = lines.reduce(0) { partial, line in
                partial + (needles(matcher).contains { line.localizedCaseInsensitiveContains($0) } ? 1 : 0)
            }
            guard count > 0 else { continue }
            add(path, "history", "shell", 90, Int64(size), false, "scrub",
                "\(count) строк(и) с упоминанием")
        }
    }

    private static func scanFinderMeta(_ matcher: TraceMatcher, into add: Add) {
        for raw in finderMetaRoots {
            let file = expand(raw) + "/.DS_Store"
            guard FileManager.default.fileExists(atPath: file) else { continue }
            for needle in needles(matcher) where dsStoreMentions(file, needle) {
                add(file, "finder-meta", raw, 75, nil, false, "delete-file",
                    "имя в метаданных Finder")
                break
            }
        }
    }

    // MARK: Прочее

    private static func scanQuarantine(_ matcher: TraceMatcher, into add: Add) {
        let db = expand("~/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2")
        guard FileManager.default.fileExists(atPath: db) else { return }
        let needle = matcher.id.isEmpty ? matcher.names.first ?? "" : matcher.id
        guard !needle.isEmpty else { return }
        let query = "select count(*) from LSQuarantineEvent where LSQuarantineDataURLString like '%\(needle)%' or LSQuarantineOriginURLString like '%\(needle)%';"
        guard let out = run("/usr/bin/sqlite3", [db, query]),
              let count = Int(out.trimmingCharacters(in: .whitespacesAndNewlines)), count > 0 else { return }
        add("sqlite:QuarantineEventsV2", "quarantine", "quarantine", 40, 0, false, "report-only",
            "\(count) записей (URL часто пуст — не улика)")
    }

    private static func scanKeychain(_ matcher: TraceMatcher, into add: Add) {
        let probes = [matcher.id, matcher.names.first ?? ""].filter { !$0.isEmpty }
        for probe in probes {
            if run("/usr/bin/security", ["find-generic-password", "-s", probe]) != nil {
                add("keychain:\(probe)", "keychain", "keychain", 60, 0, false, "report-only",
                    "элемент Keychain — удалять только вручную")
            }
        }
    }

    private static func scanProcesses(_ matcher: TraceMatcher, into add: Add) {
        guard let pattern = processPattern(matcher) else { return }
        guard let out = run("/usr/bin/pgrep", ["-fl", pattern]) else { return }
        for line in out.split(separator: "\n").prefix(10) {
            add("process:\(line)", "process", "pgrep", 70, 0, false, "report-only",
                "процесс запущен")
        }
    }

    // MARK: Диски и установщики

    private static func scanVolumes(_ matcher: TraceMatcher, query: TraceQuery, into add: Add) {
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil,
            options: []) ?? []

        for url in volumes {
            let root = url.path
            guard root != "/", !root.hasPrefix("/System/Volumes") else { continue }

            if query.scanInstallers {
                let found = runLines("/usr/bin/find", [
                    root, "-maxdepth", "3",
                    "(", "-iname", "*.dmg", "-o", "-iname", "*.pkg", "-o",
                    "-iname", "*.iso", "-o", "-iname", "*.xip", "-o", "-iname", "*.zip", ")",
                    "-print"
                ], timeout: 6)
                for path in found {
                    let name = (path as NSString).lastPathComponent
                    var score = matcher.confidence(name)
                    var action = "trash"
                    var note = "установщик на томе \(root)"
                    if score < 60 && matcher.isVendorFolder(name) {
                        score = 45
                        action = "report-only"
                        note = "вендорский установщик — проверить содержимое"
                    }
                    guard score >= 60 || (score == 45 && action == "report-only") else { continue }
                    add(path, "installer", root, score, nil, false, action, note)
                }
            }

            // Содержимое смонтированного образа (в т.ч. DMG): приложения внутри.
            let apps = runLines("/usr/bin/find", [root, "-maxdepth", "4", "-name", "*.app", "-prune", "-print"], timeout: 6)
            for path in apps {
                let name = (path as NSString).lastPathComponent
                let score = max(matcher.confidence(name), bundleConfidence(path, matcher))
                guard score >= 60 else { continue }
                add(path, "image-app", root, score, nil, false, "detach",
                    "внутри смонтированного тома")
            }
        }

        // Какие образы вообще смонтированы — полезно в отчёте.
        if let info = run("/usr/bin/hdiutil", ["info"]) {
            for line in info.split(separator: "\n") {
                guard line.contains("image-path") else { continue }
                let path = line.split(separator: ":", maxSplits: 1).last?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                guard !path.isEmpty else { continue }
                let score = matcher.confidence((path as NSString).lastPathComponent)
                guard score >= 60 else { continue }
                add(path, "installer", "hdiutil-info", score, nil, false, "detach",
                    "образ смонтирован")
            }
        }
    }

    // MARK: Вспомогательное

    typealias Add = (_ path: String, _ kind: String, _ source: String, _ confidence: Int,
                     _ bytes: Int64?, _ isSystem: Bool, _ action: String, _ note: String?) -> Void

    private static func needles(_ matcher: TraceMatcher) -> [String] {
        var out = Set<String>()
        if matcher.id.count >= 4 { out.insert(matcher.id) }
        if matcher.leaf.count >= 5 { out.insert(matcher.leaf) }
        for name in matcher.names { out.insert(name) }
        return Array(out)
    }

    private static func processPattern(_ matcher: TraceMatcher) -> String? {
        let candidates = [matcher.leaf, matcher.names.first ?? ""].filter { $0.count >= 5 }
        return candidates.first
    }

    private static func isApplicationSupport(_ root: String) -> Bool {
        root.hasSuffix("Application Support")
    }

    private static func expand(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    private static func entries(_ path: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }

    private static func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    static func byteSize(_ path: String) -> Int64 {
        let url = URL(fileURLWithPath: path)
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey]),
           values.isDirectory != true {
            return Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: [], errorHandler: { _, _ in true }) else {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            return Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        var total: Int64 = 0
        var steps = 0
        for case let item as URL in enumerator {
            steps += 1
            if steps > 50_000 { break }
            let values = try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }

    private static func matchesGlob(_ name: String, _ mask: String) -> Bool {
        // Простая поддержка «*.history» без NSPredicate.
        if mask.hasPrefix("*") { return name.hasSuffix(String(mask.dropFirst())) }
        if mask.hasSuffix("*") { return name.hasPrefix(String(mask.dropLast())) }
        return name == mask
    }

    private static func dsStoreMentions(_ path: String, _ needle: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: path) else { return false }
        for encoding in [String.Encoding.utf16BigEndian, .utf16LittleEndian] {
            if let text = String(data: data, encoding: encoding),
               text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                return true
            }
        }
        let forms = Set([needle, needle.capitalized, needle.uppercased(), needle.lowercased()])
        for form in forms {
            for encoding in [String.Encoding.utf16BigEndian, .utf16LittleEndian, .utf8] {
                if let encoded = form.data(using: encoding), data.range(of: encoded) != nil {
                    return true
                }
            }
        }
        return false
    }

    private static func darwinCacheRoot() -> String? {
        guard let raw = run("/usr/bin/getconf", ["DARWIN_USER_CACHE_DIR"]) else { return nil }
        var root = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while root.hasSuffix("/") { root.removeLast() }
        return root.isEmpty ? nil : root
    }

    private static func launchServices() -> [(bundleID: String, path: String, identifier: String)] {
        let binary = "/System/Library/Frameworks/CoreServices.framework/Frameworks/"
            + "LaunchServices.framework/Support/lsregister"
        guard let dump = run(binary, ["-dump"], timeout: 20) else { return [] }
        var records: [(String, String, String)] = []
        var bundleID = "", path = "", identifier = ""
        func stripped(_ value: String) -> String {
            value.replacingOccurrences(of: #"\s+\(0x[0-9a-fA-F]+\)$"#, with: "",
                                       options: .regularExpression)
        }
        func flush() {
            if !path.isEmpty || !identifier.isEmpty {
                records.append((stripped(bundleID), stripped(path), stripped(identifier)))
            }
            bundleID = ""; path = ""; identifier = ""
        }
        for rawLine in dump.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.hasPrefix("---") { flush(); continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "bundle id": bundleID = value
            case "path": path = value
            case "identifier": identifier = value
            default: break
            }
        }
        flush()
        return records
    }

    /// Читает Info.plist бандла: имя файла может не совпадать с bundle id.
    private static func bundleConfidence(_ path: String, _ matcher: TraceMatcher) -> Int {
        guard path.hasSuffix(".app") else { return 0 }
        let plistPath = path + "/Contents/Info.plist"
        guard let data = FileManager.default.contents(atPath: plistPath),
              let dict = (try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil)) as? [String: Any] else { return 0 }
        var best = 0
        if let identifier = dict["CFBundleIdentifier"] as? String {
            best = max(best, matcher.confidence(identifier))
        }
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = dict[key] as? String {
                best = max(best, matcher.confidence(name))
            }
        }
        return best
    }

    // MARK: Запуск процессов

    private static func run(_ executable: String, _ args: [String],
                            timeout: TimeInterval = 5) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }

        let handle = pipe.fileHandleForReading
        let lock = NSLock()
        var collected = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            let data = handle.readDataToEndOfFile()
            lock.lock(); collected = data; lock.unlock()
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }
        let timedOut = process.isRunning
        if timedOut { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        _ = group.wait(timeout: .now() + 2)
        if timedOut { return nil }
        guard process.terminationStatus == 0 else { return nil }
        lock.lock(); let data = collected; lock.unlock()
        return String(decoding: data, as: UTF8.self)
    }

    private static func runLines(_ executable: String, _ args: [String],
                                 timeout: TimeInterval = 5) -> [String] {
        guard let out = run(executable, args, timeout: timeout) else { return [] }
        return out.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }
}

// MARK: - CLI

enum TraceHuntCLI {
    static func run(_ args: [String]) -> Int32 {
        var query = TraceQuery()
        var index = 0
        while index < args.count {
            let arg = args[index]
            switch arg {
            case "--hunt":
                break
            case "--bundle-id":
                index += 1
                if index < args.count { query.bundleID = args[index] }
            case "--alias":
                index += 1
                if index < args.count { query.aliases.append(args[index]) }
            case "--history":
                query.includeHistory = true
            case "--no-volumes":
                query.scanVolumes = false
                query.scanInstallers = false
            case "--no-installers":
                query.scanInstallers = false
            case "--help", "-h":
                printUsage()
                return 0
            default:
                if !arg.hasPrefix("--") && query.raw.isEmpty { query.raw = arg }
            }
            index += 1
        }

        guard !query.raw.isEmpty || !query.bundleID.isEmpty else {
            printUsage()
            return 2
        }
        if query.raw.isEmpty { query.raw = query.bundleID }

        let report = Hunter.scan(query)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
            print(text)
        } else {
            FileHandle.standardError.write(Data("не удалось сериализовать отчёт\n".utf8))
            return 1
        }
        return 0
    }

    private static func printUsage() {
        print("""
        Использование: Krisa --hunt <имя|bundle-id> [--bundle-id <id>] [--history] [--no-volumes]

          --hunt <строка>     что искать: имя приложения или bundle id
          --bundle-id <id>    точный идентификатор (улучшает совпадения)
          --alias <строка>    дополнительное имя (можно несколько раз)
          --history           искать в истории shell и .DS_Store
          --no-volumes        не сканировать внешние тома и образы
        """)
    }
}
