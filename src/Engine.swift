import Foundation
import Darwin

// MARK: - Собственный движок «Крысы»: без Mole и без внешних утилит очистки

enum Engine {

    static let version = "0.1.2"
    static let historyFile: URL = URL(fileURLWithPath:
        NSHomeDirectory() + "/Library/Logs/krisa/history.jsonl")

    // MARK: - Состояние системы

    static func statusSnapshot() -> StatusSnapshot {
        let processInfo = ProcessInfo.processInfo
        let cpu = cpuLoad()
        let (memory, pressure) = memoryInfo()
        let disk = diskInfo()
        let swap = swapInfo()
        let (network, trash) = networkInfo()

        var score = 100
        if cpu.total > 85 { score -= 15 } else if cpu.total > 70 { score -= 6 }
        if pressure == "critical" { score -= 25 } else if pressure == "warning" { score -= 10 }
        if let disk, let used = disk.used, let total = disk.total, total > 0 {
            let fraction = Double(used) / Double(total)
            if fraction > 0.92 { score -= 15 } else if fraction > 0.85 { score -= 6 }
        }
        score = max(0, min(100, score))

        let procs = Processes.snapshot()
        let top = procs.prefix(6).map { p in
            StatusSnapshot.Proc(pid: Int(p.pid), name: p.name, cpu: p.cpu, memory: Double(p.memMB))
        }

        let memoryStruct: StatusSnapshot.Memory? = memory.map { info in
            StatusSnapshot.Memory(used: info.used, total: info.total, available: info.available,
                                  used_percent: info.total > 0 ? Double(info.used) / Double(info.total) * 100 : 0,
                                  pressure: pressure, swap_used: swap.used, swap_total: swap.total)
        }

        let cpuStruct = StatusSnapshot.CPU(usage: cpu.total, per_core: cpu.perCore,
                                           load1: cpu.load1, load5: cpu.load5, load15: cpu.load15,
                                           core_count: cpu.coreCount, logical_cpu: cpu.logicalCPU)

        return StatusSnapshot(
            host: hostName(),
            platform: "macOS " + processInfo.operatingSystemVersionString,
            uptime: formatUptime(processInfo.systemUptime),
            health_score: score,
            health_score_msg: nil,
            cpu: cpuStruct,
            memory: memoryStruct,
            disks: disk.map { [$0] },
            disk_io: nil,
            network: network,
            thermal: nil,
            trash_size: trash,
            top_processes: top,
            batteries: nil,
            procs: procs.count
        )
    }

    // MARK: - Процессор

    private static func cpuTicks() -> [[UInt64]]? {
        var numCPU: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPU, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }
        var cores: [[UInt64]] = []
        for cpu in 0..<Int(numCPU) {
            let base = cpu * Int(CPU_STATE_MAX)
            var ticks: [UInt64] = []
            for state in 0..<Int(CPU_STATE_MAX) {
                ticks.append(UInt64(bitPattern: Int64(info[base + state])))
            }
            cores.append(ticks)
        }
        return cores
    }

    private struct CPUInfo {
        let total: Double
        let perCore: [Double]
        let load1: Double
        let load5: Double
        let load15: Double
        let coreCount: Int
        let logicalCPU: Int
    }

    private static func cpuLoad() -> CPUInfo {
        var usage: Double = 0
        var perCore: [Double] = []
        if let before = cpuTicks() {
            usleep(220_000)
            if let after = cpuTicks() {
                var totalBusy: UInt64 = 0, totalAll: UInt64 = 0
                for index in 0..<min(before.count, after.count) {
                    var busy: UInt64 = 0, all: UInt64 = 0
                    for state in 0..<min(4, before[index].count) {
                        let delta = after[index][state] >= before[index][state]
                            ? after[index][state] - before[index][state] : 0
                        all += delta
                        if state != Int(CPU_STATE_IDLE) { busy += delta }
                    }
                    totalBusy += busy; totalAll += all
                    perCore.append(all > 0 ? min(100, Double(busy) / Double(all) * 100) : 0)
                }
                usage = totalAll > 0 ? min(100, Double(totalBusy) / Double(totalAll) * 100) : 0
            }
        }
        var loads = [Double](repeating: 0, count: 3)
        getloadavg(&loads, 3)
        let logical = Int(sysctlInt("hw.logicalcpu") ?? UInt64(max(perCore.count, 1)))
        let physical = Int(sysctlInt("hw.physicalcpu") ?? UInt64(max(perCore.count, 1)))
        return CPUInfo(total: usage, perCore: perCore, load1: loads[0], load5: loads[1], load15: loads[2],
                       coreCount: physical, logicalCPU: logical)
    }

    private static func hostName() -> String {
        var size = 256
        var buffer = [CChar](repeating: 0, count: size)
        if sysctlbyname("kern.hostname", &buffer, &size, nil, 0) == 0 {
            return String(cString: buffer)
        }
        return "Mac"
    }

    private static func sysctlInt(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.stride
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }

    // MARK: - Память

    private struct MemoryInfo {
        let used: Int64
        let total: Int64
        let available: Int64
    }

    private static func memoryInfo() -> (MemoryInfo?, String) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        guard result == KERN_SUCCESS else { return (nil, "normal") }
        let page = Int64(sysconf(_SC_PAGESIZE))
        let used = (Int64(stats.active_count) + Int64(stats.wire_count) + Int64(stats.compressor_page_count)) * page
        let free = Int64(stats.free_count + stats.inactive_count + stats.speculative_count) * page
        let available = min(total, max(0, free))
        let swap = swapInfo()

        let fraction = total > 0 ? Double(used) / Double(total) : 0
        let pressure: String
        if fraction > 0.92 || swap.used > swap.total / 2 { pressure = "critical" }
        else if fraction > 0.80 || swap.used > 0 { pressure = "warning" }
        else { pressure = "normal" }

        return (MemoryInfo(used: used, total: total, available: available), pressure)
    }

    private static func swapInfo() -> (used: Int64, total: Int64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return (0, 0) }
        return (Int64(usage.xsu_used), Int64(usage.xsu_total))
    }

    // MARK: - Диск и сеть

    private static func diskInfo() -> StatusSnapshot.Disk? {
        var info = statfs()
        guard statfs("/", &info) == 0 else { return nil }
        let blockSize = Int64(info.f_bsize)
        let total = Int64(info.f_blocks) * blockSize
        let free = Int64(info.f_bavail) * blockSize
        let used = max(total - free, 0)
        return StatusSnapshot.Disk(mount: "/", device: nil,
                                   used: used, total: total,
                                   used_percent: total > 0 ? Double(used) / Double(total) * 100 : 0,
                                   external: false, smart_status: nil)
    }

    private static func networkInfo() -> ([StatusSnapshot.Net]?, Int64) {
        var result: [StatusSnapshot.Net] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&pointer) == 0, let first = pointer {
            defer { freeifaddrs(pointer) }
            var cursor: UnsafeMutablePointer<ifaddrs>? = first
            while let address = cursor {
                defer { cursor = address.pointee.ifa_next }
                guard let addr = address.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
                let name = String(cString: address.pointee.ifa_name)
                if name.hasPrefix("lo") { continue }
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    result.append(StatusSnapshot.Net(name: name, rx_rate_mbs: 0, tx_rate_mbs: 0,
                                                     ip: String(cString: host)))
                }
            }
        }
        let trash = directorySize(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"), deadline: Date().addingTimeInterval(1.5))
        return (result.isEmpty ? nil : result, trash)
    }

    private static func formatUptime(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let days = total / 86400, hours = (total % 86400) / 3600, minutes = (total % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        return "\(hours)h \(minutes)m"
    }

    // MARK: - Очистка (собственный сканер безопасных мест)

    /// Сканирует только заведомо пересоздаваемые места: кэши сторонних приложений,
    /// DerivedData Xcode, старые отчёты о сбоях, Корзину.
    static func scanClean() -> (sections: [CleanSection], total: Int64, count: Int) {
        let home = NSHomeDirectory()
        let deadline = Date().addingTimeInterval(20)
        var sections: [CleanSection] = []

        // 1. Кэши приложений (кроме Apple).
        if let names = try? FileManager.default.contentsOfDirectory(atPath: home + "/Library/Caches") {
            var section = CleanSection(title: "Кэши приложений")
            for name in names where !name.hasPrefix("com.apple.") && !name.hasPrefix(".") {
                if Date() > deadline { break }
                let path = home + "/Library/Caches/" + name
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { continue }
                let size = directorySize(URL(fileURLWithPath: path), deadline: deadline)
                section.items.append(CleanItem(path: path, bytes: size))
                section.bytes += size
            }
            if !section.items.isEmpty { sections.append(section) }
        }

        // 2. DerivedData Xcode.
        if let names = try? FileManager.default.contentsOfDirectory(atPath: home + "/Library/Developer/Xcode/DerivedData") {
            var section = CleanSection(title: "Кэш Xcode (DerivedData)")
            for name in names where !name.hasPrefix(".") {
                let path = home + "/Library/Developer/Xcode/DerivedData/" + name
                let size = directorySize(URL(fileURLWithPath: path), deadline: deadline)
                section.items.append(CleanItem(path: path, bytes: size))
                section.bytes += size
            }
            if !section.items.isEmpty { sections.append(section) }
        }

        // 3. Отчёты о сбоях старше 7 дней.
        let reports = home + "/Library/Logs/DiagnosticReports"
        if let names = try? FileManager.default.contentsOfDirectory(atPath: reports) {
            var section = CleanSection(title: "Старые отчёты о сбоях")
            let cutoff = Date().addingTimeInterval(-7 * 86400)
            for name in names where !name.hasPrefix(".") {
                let path = reports + "/" + name
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                      let date = attrs[.modificationDate] as? Date, date < cutoff,
                      let size = attrs[.size] as? NSNumber else { continue }
                section.items.append(CleanItem(path: path, bytes: size.int64Value))
                section.bytes += size.int64Value
            }
            if !section.items.isEmpty { sections.append(section) }
        }

        // 4. Корзина.
        let trash = home + "/.Trash"
        if let names = try? FileManager.default.contentsOfDirectory(atPath: trash) {
            var section = CleanSection(title: "Корзина")
            for name in names where !name.hasPrefix(".") {
                if Date() > deadline { break }
                let path = trash + "/" + name
                let size = directorySize(URL(fileURLWithPath: path), deadline: deadline)
                section.items.append(CleanItem(path: path, bytes: size))
                section.bytes += size
            }
            if !section.items.isEmpty { sections.append(section) }
        }

        let total = sections.reduce(Int64(0)) { $0 + $1.bytes }
        let count = sections.reduce(0) { $0 + $1.items.count }
        return (sections, total, count)
    }

    /// Удаляет элементы из предпросмотра. Возвращает освобождённое место и число объектов.
    static func clean(_ sections: [CleanSection], progress: @escaping (String) -> Void = { _ in }) throws -> (freed: Int64, items: Int) {
        let before = freeSpace()
        let started = Date()
        var removed = 0
        var failed = 0

        for section in sections {
            progress(section.title)
            for item in section.items {
                // Защита: удаляем только внутри разрешённых мест.
                guard isSafeCleanPath(item.path) else { failed += 1; continue }
                guard FileManager.default.fileExists(atPath: item.path) || (try? FileManager.default.attributesOfItem(atPath: item.path)) != nil else { continue }
                do {
                    try FileManager.default.removeItem(atPath: item.path)
                    removed += 1
                } catch {
                    failed += 1
                }
            }
        }
        let after = freeSpace()
        let freed = max(after - before, 0)
        recordHistory(command: "clean", started: started, ended: Date(), items: removed,
                      bytes: freed, note: failed > 0 ? "не удалось: \(failed)" : "")
        return (freed, removed)
    }

    private static func isSafeCleanPath(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        let allowed = [home + "/Library/Caches/", home + "/Library/Developer/Xcode/DerivedData/",
                       home + "/Library/Logs/DiagnosticReports/", home + "/.Trash/"]
        return allowed.contains { path.hasPrefix($0) } && !path.contains("/../")
    }

    // MARK: - Анализ диска

    static func analyze(path: String) -> DiskReport {
        let deadline = Date().addingTimeInterval(20)
        let url = URL(fileURLWithPath: path)
        let keys: [URLResourceKey] = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                                    options: [.skipsHiddenFiles])) ?? []

        var entries: [DiskReport.Entry] = []
        var large: [(URL, Int64)] = []
        var totalFiles = 0
        var totalSize: Int64 = 0
        var partial = false

        for child in children {
            if Date() > deadline { partial = true; break }
            let isDir = (try? child.resourceValues(forKeys: Set([.isDirectoryKey])))?.isDirectory ?? false
            var childTotal: Int64 = 0
            if isDir {
                if let enumerator = FileManager.default.enumerator(
                    at: child, includingPropertiesForKeys: keys, options: [],
                    errorHandler: { _, _ in true }
                ) {
                    for case let file as URL in enumerator {
                        if Date() > deadline { partial = true; break }
                        let values = try? file.resourceValues(forKeys: Set(keys))
                        if values?.isDirectory == true { continue }
                        let size = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
                        childTotal += size
                        totalFiles += 1
                        if size > 20_000_000 {
                            large.append((file, size))
                            if large.count > 60 {
                                large.sort { $0.1 > $1.1 }
                                large.removeLast(large.count - 20)
                            }
                        }
                    }
                }
            } else {
                let values = try? child.resourceValues(forKeys: Set(keys))
                let size = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
                childTotal = size
                totalFiles += 1
                if size > 20_000_000 { large.append((child, size)) }
            }
            totalSize += childTotal
            entries.append(DiskReport.Entry(name: child.lastPathComponent, path: child.path,
                                            size: childTotal, is_dir: isDir,
                                            scan_status: partial ? "partial" : "complete"))
        }

        entries.sort { $0.bytes > $1.bytes }
        large.sort { $0.1 > $1.1 }

        return DiskReport(scan_status: partial ? "partial" : "complete",
                          path: path, overview: false, entries: entries,
                          large_files: large.prefix(10).map {
                              DiskReport.Entry(name: $0.0.lastPathComponent, path: $0.0.path,
                                               size: $0.1, is_dir: false, scan_status: "complete")
                          },
                          total_size: totalSize, total_files: totalFiles)
    }

    // MARK: - Журнал

    static func recordHistory(command: String, started: Date, ended: Date, items: Int, bytes: Int64, note: String = "") {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let entry: [String: Any] = [
            "command": command,
            "run_id": UUID().uuidString,
            "started_at": formatter.string(from: started),
            "ended_at": formatter.string(from: ended),
            "items": items,
            "size": Sizes.human(bytes),
            "operation_count": items,
            "attribution": "run",
            "note": note
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: entry) else { return }
        let directory = historyFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: historyFile) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.write(contentsOf: Data("\n".utf8))
        } else {
            try? (data + Data("\n".utf8)).write(to: historyFile)
        }
    }

    static func history(limit: Int = 50) -> HistoryReport {
        guard let text = try? String(contentsOf: historyFile, encoding: .utf8) else {
            return HistoryReport(sessions: [], limit: limit)
        }
        var sessions: [HistoryReport.Session] = []
        for line in text.split(separator: "\n").reversed() {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            sessions.append(HistoryReport.Session(
                command: object["command"] as? String,
                run_id: object["run_id"] as? String,
                started_at: object["started_at"] as? String,
                ended_at: object["ended_at"] as? String,
                items: object["items"] as? Int,
                size: object["size"] as? String,
                operation_count: object["operation_count"] as? Int,
                attribution: object["attribution"] as? String
            ))
            if sessions.count >= limit { break }
        }
        return HistoryReport(sessions: sessions, limit: limit)
    }

    // MARK: - Вспомогательное

    static func freeSpace() -> Int64 {
        let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/")
        return (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
    }

    static func directorySize(_ url: URL, deadline: Date? = nil) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                              options: [], errorHandler: { _, _ in true }) else {
            let values = try? url.resourceValues(forKeys: Set(keys))
            return Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        var total: Int64 = 0
        var counter = 0
        for case let item as URL in enumerator {
            if let deadline, Date() > deadline { break }
            let values = try? item.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == true {
                total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            }
        }
        if let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true {
            total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
    }
}

// MARK: - Размеры

enum Sizes {
    static func parse(_ raw: String) -> Int64 {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard let match = text.range(of: #"([0-9]+([.,][0-9]+)?)\s*(B|KB|MB|GB|TB|КБ|МБ|ГБ)"#,
                                     options: .regularExpression) else { return 0 }
        let token = String(text[match]).replacingOccurrences(of: ",", with: ".")
        let numberText = token.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(numberText) else { return 0 }
        let unit = token.uppercased()
        let power: Double
        if unit.hasSuffix("TB") { power = 1e12 }
        else if unit.hasSuffix("GB") || unit.hasSuffix("ГБ") { power = 1e9 }
        else if unit.hasSuffix("MB") || unit.hasSuffix("МБ") { power = 1e6 }
        else if unit.hasSuffix("KB") || unit.hasSuffix("КБ") { power = 1e3 }
        else { power = 1 }
        return Int64(value * power)
    }

    static func human(_ bytes: Int64) -> String {
        let value = Double(bytes)
        func text(_ number: Double, _ unit: String) -> String {
            let formatted = String(format: "%.1f", number).replacingOccurrences(of: ".", with: ",")
            let trimmed = formatted.hasSuffix(",0") ? String(formatted.dropLast(2)) : formatted
            return trimmed + " " + unit
        }
        if value >= 1e12 { return text(value / 1e12, "ТБ") }
        if value >= 1e9 { return text(value / 1e9, "ГБ") }
        if value >= 1e6 { return text(value / 1e6, "МБ") }
        if value >= 1e3 { return text(value / 1e3, "КБ") }
        return "\(Int(bytes)) Б"
    }
}
