import Foundation

// MARK: - Полное удаление программы по пути к приложению

extension Apps {

    struct ProgramRemovalResult {
        let appName: String
        let removed: Int
        let freed: Int64
        let failures: [String]
        let stopped: Int
    }

    /// Находит .app, которому принадлежит процесс (если процесс запущен из приложения).
    static func appBundlePath(for process: ProcInfo) -> String? {
        var text = ""
        if process.path.contains(".app/") {
            text = process.path
        } else if Suspicious.isInterpreter(process.path), process.command.hasPrefix(process.path + " /") {
            text = String(process.command.dropFirst(process.path.count)).trimmingCharacters(in: .whitespaces)
        }
        guard let range = text.range(of: ".app/") else { return nil }
        let bundlePath = String(text[..<range.lowerBound]) + ".app"
        guard bundlePath.hasPrefix("/"),
              bundlePath.hasSuffix(".app"),
              FileManager.default.fileExists(atPath: bundlePath) else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: bundlePath, isDirectory: &isDir), isDir.boolValue else { return nil }
        guard !bundlePath.hasPrefix("/System/"), bundlePath != Bundle.main.bundleURL.path else { return nil }
        return bundlePath
    }

    /// Останавливает процессы приложения, выгружает его автозапуск и удаляет приложение
    /// вместе с файлами, личными данными, следами и регистрацией пакетов.
    static func removeProgram(appPath: String, permanent: Bool,
                              progress: @escaping (String) -> Void) -> ProgramRemovalResult {
        let url = URL(fileURLWithPath: appPath)
        let name = url.deletingPathExtension().lastPathComponent

        // 1. Останавливаем процессы этого приложения (только свои).
        progress("Останавливаю процессы «\(name)»…")
        let running = Processes.snapshot().filter { Processes.belongsToApp($0, appPath: appPath) }
        var stopped = 0
        for process in running {
            if Processes.terminate(process, signal: SIGTERM) == nil { stopped += 1 }
        }
        if stopped > 0 { Thread.sleep(forTimeInterval: 0.5) }
        let stillRunning = Processes.snapshot().filter { Processes.belongsToApp($0, appPath: appPath) }
        for process in stillRunning where process.canKill {
            if Processes.terminate(process, signal: SIGKILL) == nil { stopped += 1 }
        }

        // 2. Выгружаем элементы автозапуска, которые запускают это приложение.
        let launches = Autostart.scan().filter { item in
            guard !item.isSystem else { return false }
            let payload = item.payload ?? item.program
            return payload == appPath || payload.hasPrefix(appPath + "/")
        }
        for item in launches {
            progress("Останавливаю автозапуск «\(item.label)»…")
            Autostart.stop(item)
        }

        // 3. Собираем всё, что относится к приложению.
        progress("Ищу следы «\(name)»…")
        let bundleID = Bundle(url: url)?.bundleIdentifier ?? ""
        let entry = AppEntry(id: appPath, name: name, bundleID: bundleID, path: appPath,
                             source: "App", uninstallName: name, bytes: 0)
        let plan = Apps.plan(for: entry)
        let traces = Leftovers.scan(bundleID: bundleID, name: name)

        var targets: [(path: String, bytes: Int64)] = []
        var seen = Set<String>()
        func add(_ path: String, _ bytes: Int64 = 0) {
            guard !path.isEmpty, seen.insert(path).inserted else { return }
            targets.append((path, bytes))
        }

        if plan.files.isEmpty { add(appPath) }
        for file in plan.files where !file.isSystem { add(file.path, file.bytes) }
        for data in plan.data where !data.isSystem { add(data.path, data.bytes) }
        for kept in plan.kept { add(kept.path, kept.bytes) }
        for trace in traces { add(trace.path, trace.bytes) }
        for item in launches { add(item.plist) }

        let userTargets = targets.filter { !Apps.requiresAdmin($0.path) }
        let adminTargets = targets.filter { Apps.requiresAdmin($0.path) }

        progress("Удаляю…")
        var removed = 0
        var freed: Int64 = 0
        var failures: [String] = []

        let userResult = Apps.removePaths(userTargets, permanent: permanent)
        removed += userResult.removed
        freed += userResult.freed
        failures += userResult.failures

        if !adminTargets.isEmpty {
            progress("Нужны права администратора…")
            let adminResult = Apps.removeWithAdmin(adminTargets.map { $0.path })
            removed += adminResult.removed
            failures += adminResult.failures
        }

        return ProgramRemovalResult(appName: name, removed: removed, freed: freed,
                                    failures: failures, stopped: stopped)
    }
}
