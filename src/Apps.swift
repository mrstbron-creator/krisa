import Foundation
import AppKit

// MARK: - Приложение в системе

struct AppEntry: Identifiable, Hashable {
    let id: String
    let name: String
    let bundleID: String
    let path: String
    let source: String
    let uninstallName: String
    let bytes: Int64

    static func == (lhs: AppEntry, rhs: AppEntry) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - План удаления (собственный сканер, без внешних утилит)

struct UninstallPlan {
    struct Item: Identifiable {
        let id = UUID()
        let path: String
        let raw: String
        let bytes: Int64
        let isSystem: Bool
    }

    var files: [Item] = []
    var data: [Item] = []
    var kept: [Item] = []

    var removable: [Item] { files + data }
    var totalBytes: Int64 { (files + data + kept).reduce(0) { $0 + $1.bytes } }
}

// MARK: - Список приложений, план и удаление

enum Apps {

    /// Поиск .app отдельным процессом find: если диск «задумал», процесс убивается,
    /// а приложение остаётся живым.
    private static func findApps(in root: String, maxDepth: Int, timeout: TimeInterval) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/find")
        process.arguments = [root, "-maxdepth", String(maxDepth), "-name", "*.app", "-prune", "-print"]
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

        do { try process.run() } catch { return [] }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        pipe.fileHandleForReading.readabilityHandler = nil

        lock.lock()
        let data = collected
        lock.unlock()

        return (String(data: data, encoding: .utf8) ?? "")
            .split(separator: "\n")
            .map(String.init)
            .filter { $0.hasSuffix(".app") }
    }

    /// Все приложения: /Applications, ~/Applications, папки вендоров и внешние диски.
    static func discover() -> [AppEntry] {
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeIsInternalKey, .volumeIsBrowsableKey],
            options: [.skipHiddenVolumes]
        ) ?? []

        var paths: [String] = []
        var seen = Set<String>()
        for root in ["/Applications", NSHomeDirectory() + "/Applications"] {
            for path in findApps(in: root, maxDepth: 4, timeout: 8) where seen.insert(path).inserted {
                paths.append(path)
            }
        }
        for url in volumes {
            guard let values = try? url.resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsBrowsableKey]),
                  values.volumeIsBrowsable != false, values.volumeIsInternal == false else { continue }
            for path in findApps(in: url.path, maxDepth: 2, timeout: 6) where seen.insert(path).inserted {
                paths.append(path)
            }
        }

        var found: [AppEntry] = []
        let ownBundle = Bundle.main.bundleURL.path
        for full in paths {
            if full.hasPrefix("/System/") || full == ownBundle { continue }
            let plistPath = full + "/Contents/Info.plist"
            var name = (full as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
            var identifier = ""
            if let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
               let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] {
                name = (dict["CFBundleDisplayName"] as? String)
                    ?? (dict["CFBundleName"] as? String)
                    ?? name
                identifier = (dict["CFBundleIdentifier"] as? String) ?? ""
            }
            if identifier.hasPrefix("com.apple.") { continue }

            found.append(AppEntry(id: full, name: name, bundleID: identifier, path: full,
                                  source: "App", uninstallName: name, bytes: 0))
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func list() -> [AppEntry] { discover() }

    /// План удаления: сам бандл + всё, что находит собственный сканер следов.
    static func plan(for app: AppEntry) -> UninstallPlan {
        var plan = UninstallPlan()
        plan.files.append(UninstallPlan.Item(path: app.path, raw: app.path, bytes: app.bytes, isSystem: false))
        let traces = Leftovers.scan(bundleID: app.bundleID, name: app.name)
        for trace in traces {
            plan.data.append(UninstallPlan.Item(path: trace.path, raw: trace.path,
                                                bytes: trace.bytes, isSystem: trace.isSystem))
        }
        return plan
    }

    /// Нужны ли права администратора, чтобы стереть этот путь.
    static func requiresAdmin(_ path: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        if !FileManager.default.isWritableFile(atPath: parent) { return true }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            return !FileManager.default.isWritableFile(atPath: path)
        }
        return false
    }

    /// Удаление с правами администратора. Без временных скриптов: команда передаётся напрямую.
    static func removeWithAdmin(_ paths: [String]) -> (removed: Int, failures: [String]) {
        let safe = paths.filter { isSafe($0) && FileManager.default.fileExists(atPath: $0) }
        guard !safe.isEmpty else { return (0, []) }

        let command = "/bin/rm -rf -- " + safe.map { quote($0) }.joined(separator: " ")
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        let ok = NSAppleScript(source: source)?.executeAndReturnError(&error) != nil && error == nil
        guard ok else { return (0, safe) }
        let remaining = safe.filter { FileManager.default.fileExists(atPath: $0) }
        return (safe.count - remaining.count, remaining)
    }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Защита от случайного удаления системного.
    static func isSafe(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path != "/" else { return false }
        if path == "/Users" || path == NSHomeDirectory() { return false }
        if path == "/Volumes" { return false }
        let components = path.split(separator: "/")
        if components.count == 2, components[0] == "Volumes" { return false }

        // /usr/local — пользовательская зона (Homebrew и скрипты), её можно чистить.
        if path == "/usr/local" || path.hasPrefix("/usr/local/") { return true }
        let forbidden = ["/System", "/bin", "/sbin", "/usr", "/etc", "/private/etc",
                         "/private/var", "/var", "/dev", "/Applications/Finder.app",
                         "/Applications/Safari.app"]
        for prefix in forbidden where path == prefix || path.hasPrefix(prefix + "/") {
            if prefix == "/private/var", path.hasPrefix("/private/var/folders/") { continue }
            if prefix == "/var", path.hasPrefix("/var/folders/") { continue }
            return false
        }
        return true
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

    /// Удаление произвольного набора путей (файлы, данные, следы).
    static func removePaths(_ targets: [(path: String, bytes: Int64)],
                            permanent: Bool) -> (removed: Int, freed: Int64, failures: [String]) {
        var seen = Set<String>()
        var removed = 0
        var freed: Int64 = 0
        var failures: [String] = []

        for item in targets where !seen.contains(item.path) {
            seen.insert(item.path)
            guard isSafe(item.path) else { failures.append(item.path); continue }
            guard FileManager.default.fileExists(atPath: item.path) || (try? FileManager.default.attributesOfItem(atPath: item.path)) != nil else { continue }
            let size = item.bytes > 0 ? item.bytes : sizeOf(item.path)
            do {
                if permanent {
                    try FileManager.default.removeItem(atPath: item.path)
                } else {
                    try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
                }
                removed += 1
                freed += size
            } catch {
                failures.append(item.path)
            }
        }
        return (removed, freed, failures)
    }
}
