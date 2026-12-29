import Foundation

// MARK: - Элемент автозапуска

enum LaunchKind: String {
    case userAgent = "Агент пользователя"
    case agent = "Агент"
    case daemon = "Демон"
}

struct LaunchItem: Identifiable {
    let plist: String
    let label: String
    let program: String
    let args: [String]
    let kind: LaunchKind
    let trust: Trust
    let isSystem: Bool

    var id: String { plist }
    var command: String { args.isEmpty ? program : args.joined(separator: " ") }

    /// Что реально запускается: у интерпретатора это файл-скрипт из аргументов.
    var payload: String? {
        if !Suspicious.isInterpreter(program) { return program.isEmpty ? nil : program }
        return args.dropFirst().first { Autostart.isFile($0) }
    }

    var systemLabel: String { isSystem ? "Система macOS" : "Сторонние" }
}

// MARK: - Автозапуск: чтение и удаление

enum Autostart {

    private static var home: String { NSHomeDirectory() }

    private static let directories: [(path: String, kind: LaunchKind, system: Bool)] = [
        (NSHomeDirectory() + "/Library/LaunchAgents", .userAgent, false),
        ("/Library/LaunchAgents", .agent, false),
        ("/Library/LaunchDaemons", .daemon, false),
        ("/System/Library/LaunchAgents", .agent, true),
        ("/System/Library/LaunchDaemons", .daemon, true),
        ("/Library/Apple/System/Library/LaunchAgents", .agent, true),
        ("/Library/Apple/System/Library/LaunchDaemons", .daemon, true)
    ]

    static func isFile(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return path.hasPrefix("/") && FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
    }

    /// Все plist автозапуска. Системные (macOS) отличаются по расположению и подписи.
    static func scan() -> [LaunchItem] {
        var items: [LaunchItem] = []
        for dir in directories {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for file in files where file.hasSuffix(".plist") {
                let path = dir.path + "/" + file
                guard let dict = NSDictionary(contentsOfFile: path) else { continue }
                let args = dict["ProgramArguments"] as? [String] ?? []
                let program = (dict["Program"] as? String) ?? args.first ?? ""
                let label = (dict["Label"] as? String) ?? file
                let trust = dir.system ? .apple : TrustCheck.trust(program)
                // Системным считаем то, что лежит в защищённых SIP-папках Apple,
                // либо запускает бинарник, подписанный Apple.
                let isSystem = dir.system || trust == .apple
                items.append(LaunchItem(plist: path, label: label, program: program, args: args,
                                        kind: dir.kind, trust: trust, isSystem: isSystem))
            }
        }
        return items.sorted { lhs, rhs in
            if lhs.isSystem != rhs.isSystem { return !lhs.isSystem }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }
    }

    /// Задачи cron текущего пользователя (только показ).
    static func cronText() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/crontab")
        process.arguments = ["-l"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return "" }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("#") || text.isEmpty ? "" : text
    }

    /// Выгружает элемент из launchd. Ошибки не критичны: plist всё равно удаляется.
    /// Выгружает элемент из launchd. Ошибки не критичны: plist всё равно удаляется.
    static func stop(_ item: LaunchItem) {
        if item.kind == .daemon {
            let command = "/bin/launchctl bootout system \(Apps.quote(item.plist))"
            _ = runAsAdmin(command)
        } else {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["bootout", "gui/\(getuid())", item.plist]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
    }

    private static func runAsAdmin(_ command: String) -> Bool {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return result != nil && error == nil
    }

    static func outerApp(_ path: String) -> String? {
        if let range = path.range(of: ".app/") {
            return String(path[..<range.lowerBound]) + ".app"
        }
        if path.hasSuffix(".app") { return path }
        return nil
    }

    struct RemovalResult {
        let removed: Int
        let failures: [String]
        let note: String
    }

    /// Полное удаление: остановить автозапуск, убрать plist, программу и (для .app) её следы.
    static func remove(_ item: LaunchItem, permanent: Bool, progress: @escaping (String) -> Void) -> RemovalResult {
        guard !item.isSystem else {
            return RemovalResult(removed: 0, failures: [], note: "Системные элементы macOS защищены и не удаляются.")
        }

        var targets: [(path: String, bytes: Int64)] = []
        var seen = Set<String>()
        func add(_ path: String, _ bytes: Int64 = 0) {
            guard !path.isEmpty, seen.insert(path).inserted else { return }
            targets.append((path, bytes))
        }

        progress("Останавливаю «\(item.label)»…")
        stop(item)
        add(item.plist)

        var note = ""
        if let payload = item.payload, let outer = outerApp(payload) {
            // Запускается приложение: убираем его целиком вместе с собственными следами.
            let name = (outer as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
            let bundleID = Bundle(path: outer)?.bundleIdentifier ?? ""
            let entry = AppEntry(id: outer, name: name, bundleID: bundleID, path: outer,
                                 source: "App", uninstallName: name, bytes: 0)
            progress("Ищу следы «\(name)»…")
            let plan = Apps.plan(for: entry)
            let traces = Leftovers.scan(bundleID: bundleID, name: name)

            if plan.files.isEmpty { add(outer, 0) }
            for file in plan.files where !file.isSystem { add(file.path, file.bytes) }
            for data in plan.data where !data.isSystem { add(data.path, data.bytes) }
            for kept in plan.kept { add(kept.path, kept.bytes) }
            for trace in traces where !trace.isSystem { add(trace.path, trace.bytes) }
            note = "Приложение «\(name)» и его следы."
        } else if let payload = item.payload {
            add(payload)
            note = "Файл программы: \(payload)"
        } else if !item.program.isEmpty, !Suspicious.isInterpreter(item.program), isFile(item.program) {
            add(item.program)
            note = "Файл программы: \(item.program)"
        } else {
            note = "Удалён только элемент автозапуска."
        }

        let userTargets = targets.filter { !Apps.requiresAdmin($0.path) }
        let adminTargets = targets.filter { Apps.requiresAdmin($0.path) }

        progress("Удаляю…")
        var removed = 0
        var failures: [String] = []

        let userResult = Apps.removePaths(userTargets, permanent: permanent)
        removed += userResult.removed
        failures += userResult.failures

        if !adminTargets.isEmpty {
            progress("Нужны права администратора…")
            let adminResult = Apps.removeWithAdmin(adminTargets.map { $0.path })
            removed += adminResult.removed
            failures += adminResult.failures
        }

        return RemovalResult(removed: removed, failures: failures, note: note)
    }
}
