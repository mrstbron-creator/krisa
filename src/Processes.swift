import Foundation
import Darwin

// MARK: - Процесс

struct ProcInfo: Identifiable {
    let pid: Int32
    let ppid: Int32
    let uid: UInt32
    let cpu: Double
    let memMB: Int
    let started: String
    let path: String
    let command: String
    let trust: Trust

    var id: Int32 { pid }
    var name: String { (path as NSString).lastPathComponent }
    var isSystem: Bool { trust == .apple || path.hasPrefix("/System/") || path.hasPrefix("/usr/libexec/") }
    var canKill: Bool {
        pid > 1 && uid == getuid() && pid != getpid() && !ProcInfo.untouchable.contains(name)
    }

    /// Завершить нельзя даже с правами администратора (ядро, launchd).
    var isUnkillable: Bool { pid <= 1 || name == "kernel_task" }

    static let untouchable: Set<String> = ["kernel_task", "launchd", "WindowServer", "loginwindow"]
}

// MARK: - Сбор процессов

enum Processes {

    private static let known: [String: String] = [
        "kernel_task": "Ядро macOS. Высокая нагрузка часто означает, что система сдерживает перегрев.",
        "WindowServer": "Рисует все окна и анимации.",
        "mds": "Spotlight: управляет поиском.",
        "mds_stores": "Spotlight: ведёт индекс файлов.",
        "mdworker_shared": "Spotlight: читает файлы для индекса.",
        "photoanalysisd": "Фото: распознаёт лица и объекты.",
        "cloudd": "Синхронизация iCloud.",
        "bird": "iCloud Drive.",
        "backupd": "Резервная копия Time Machine.",
        "trustd": "Проверяет сертификаты.",
        "syspolicyd": "Gatekeeper: проверяет программы.",
        "coreaudiod": "Звук.",
        "bluetoothd": "Bluetooth.",
        "launchd": "Запускает все процессы системы.",
        "loginwindow": "Сеанс пользователя.",
        "Finder": "Файлы и рабочий стол.",
        "Dock": "Dock и Mission Control."
    ]

    static func describe(_ p: ProcInfo) -> String {
        if let text = known[p.name] { return text }
        if let range = p.path.range(of: ".app/") {
            let app = (String(p.path[..<range.lowerBound]) as NSString).lastPathComponent
            return "Часть приложения «\(app)»."
        }
        if p.path.hasPrefix("/System/") || p.path.hasPrefix("/usr/libexec/") || p.path.hasPrefix("/usr/sbin/") {
            return "Системная служба macOS."
        }
        return "Неизвестно. Смотри путь."
    }

    /// Снимок всех процессов. Тяжёлый вызов — запускать в фоне.
    static func snapshot() -> [ProcInfo] {
        guard let list = run("/bin/ps", ["-axwwo", "pid=,ppid=,uid=,%cpu=,rss=,lstart=,comm="]) else { return [] }
        var commands: [Int32: String] = [:]
        for line in run("/bin/ps", ["-axwwo", "pid=,args="])?.split(separator: "\n") ?? [] {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2, let pid = Int32(parts[0]) { commands[pid] = String(parts[1]) }
        }

        return list.split(separator: "\n").compactMap { line -> ProcInfo? in
            let fields = line.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: true)
            guard fields.count == 11,
                  let pid = Int32(fields[0]), let ppid = Int32(fields[1]),
                  let uid = UInt32(fields[2]), let cpu = Double(fields[3]),
                  let rss = Int(fields[4]) else { return nil }
            let path = String(fields[10]).trimmingCharacters(in: .whitespaces)
            return ProcInfo(pid: pid, ppid: ppid, uid: uid, cpu: cpu, memMB: rss / 1024,
                            started: fields[5...9].joined(separator: " "),
                            path: path, command: commands[pid] ?? "",
                            trust: TrustCheck.trust(path))
        }.sorted { $0.cpu > $1.cpu }
    }

    /// Принадлежит ли процесс приложению: сам бинарник внутри .app или интерпретатор,
    /// запущенный с путём внутри .app (а не любой shell, в командной строке которого
    /// просто упомянут этот путь).
    static func belongsToApp(_ p: ProcInfo, appPath: String) -> Bool {
        if p.path == appPath || p.path.hasPrefix(appPath + "/") { return true }
        if Suspicious.isInterpreter(p.path) {
            return p.command.hasPrefix(p.path + " " + appPath)
        }
        return false
    }

    /// Процесс и все его потомки, которые можно завершить.
    static func family(of root: ProcInfo, in all: [ProcInfo]) -> [ProcInfo] {
        var result = [root]
        var seen: Set<Int32> = [root.pid]
        var index = 0
        while index < result.count {
            let parent = result[index].pid
            for child in all where child.ppid == parent && seen.insert(child.pid).inserted {
                result.append(child)
            }
            index += 1
        }
        return result.filter { $0.canKill }
    }

    /// Завершает процесс (и потомков). Перед этим сверяет PID, время старта и путь,
    /// чтобы не убить другой процесс, получивший тот же номер.
    static func terminate(_ target: ProcInfo, signal: Int32) -> String? {
        let fresh = snapshot()
        guard let root = fresh.first(where: {
            $0.pid == target.pid && $0.started == target.started && $0.path == target.path
        }) else { return "\(target.name) уже завершился." }

        var failures = 0
        for process in family(of: root, in: fresh).reversed() {
            if Darwin.kill(process.pid, signal) != 0 && errno != ESRCH { failures += 1 }
        }
        if failures > 0 {
            return "\(target.name): часть процессов не завершилась. Попробуйте принудительное завершение."
        }
        return nil
    }

    /// Завершение через права администратора: для системных и чужих процессов.
    static func terminateWithAdmin(_ target: ProcInfo) -> String? {
        guard !target.isUnkillable else {
            return "«\(target.name)» — часть ядра macOS: завершить нельзя даже с правами администратора."
        }
        let fresh = snapshot()
        guard let root = fresh.first(where: {
            $0.pid == target.pid && $0.started == target.started && $0.path == target.path
        }) else { return "\(target.name) уже завершился." }

        // Собираем процесс и всех его потомков, независимо от владельца.
        var pids: [Int32] = [root.pid]
        var seen: Set<Int32> = [root.pid]
        var index = 0
        while index < pids.count {
            let parent = pids[index]
            for process in fresh where process.ppid == parent && seen.insert(process.pid).inserted {
                pids.append(process.pid)
            }
            index += 1
        }

        let command = "/bin/kill -9 " + pids.map(String.init).joined(separator: " ") + " 2>/dev/null; exit 0"
        let source = "do shell script \"\(command)\" with administrator privileges"
        var error: NSDictionary?
        _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            let message = (error[NSAppleScript.errorMessage] as? String) ?? "неизвестная ошибка"
            return "Не удалось завершить «\(target.name)»: \(message)"
        }
        usleep(400_000)
        let after = snapshot()
        if after.contains(where: { $0.pid == root.pid && $0.started == root.started && $0.path == root.path }) {
            return "Не удалось завершить «\(target.name)» — система защитила процесс."
        }
        return nil
    }

    private static func run(_ tool: String, _ args: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        // UTF-8 обязателен: при LC_ALL=C ps экранирует не-ASCII в командной строке
        process.environment = ["LC_ALL": "en_US.UTF-8", "LANG": "en_US.UTF-8"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
