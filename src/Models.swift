import Foundation

// MARK: - Состояние системы (mo status --json)

struct StatusSnapshot: Decodable {
    struct CPU: Decodable {
        let usage: Double?
        let per_core: [Double]?
        let load1: Double?
        let load5: Double?
        let load15: Double?
        let core_count: Int?
        let logical_cpu: Int?
    }
    struct Memory: Decodable {
        let used: Int64?
        let total: Int64?
        let available: Int64?
        let used_percent: Double?
        let pressure: String?
        let swap_used: Int64?
        let swap_total: Int64?
    }
    struct Disk: Decodable {
        let mount: String?
        let device: String?
        let used: Int64?
        let total: Int64?
        let used_percent: Double?
        let external: Bool?
        let smart_status: String?
    }
    struct DiskIO: Decodable {
        let read_rate: Double?
        let write_rate: Double?
    }
    struct Net: Decodable {
        let name: String?
        let rx_rate_mbs: Double?
        let tx_rate_mbs: Double?
        let ip: String?
    }
    struct Thermal: Decodable {
        let cpu_temp: Double?
        let gpu_temp: Double?
        let fan_speed: Double?
        let fan_count: Int?
    }
    struct Proc: Decodable {
        let pid: Int?
        let name: String?
        let cpu: Double?
        let memory: Double?
    }
    struct Battery: Decodable {
        let percent: Double?
        let charging: Bool?
    }

    let host: String?
    let platform: String?
    let uptime: String?
    let health_score: Int?
    let health_score_msg: String?
    let cpu: CPU?
    let memory: Memory?
    let disks: [Disk]?
    let disk_io: DiskIO?
    let network: [Net]?
    let thermal: Thermal?
    let trash_size: Int64?
    let top_processes: [Proc]?
    let batteries: [Battery]?
    let procs: Int?
}

// MARK: - Анализ диска (mo analyze --json)

struct DiskReport: Decodable {
    struct Entry: Decodable, Identifiable {
        let name: String
        let path: String
        let size: Int64?
        let is_dir: Bool?
        let scan_status: String?

        var id: String { path }
        var bytes: Int64 { size ?? 0 }
    }

    let scan_status: String?
    let path: String?
    let overview: Bool?
    let entries: [Entry]?
    let large_files: [Entry]?
    let total_size: Int64?
    let total_files: Int?
}

// MARK: - Журнал (mo history --json)

struct HistoryReport: Decodable {
    struct Session: Decodable, Identifiable {
        let command: String?
        let run_id: String?
        let started_at: String?
        let ended_at: String?
        let items: Int?
        let size: String?
        let operation_count: Int?
        let attribution: String?

        var id: String { run_id ?? UUID().uuidString }
    }
    let sessions: [Session]?
    let limit: Int?
}

// MARK: - Разбор предпросмотра очистки

struct CleanSection: Identifiable {
    let id = UUID()
    let title: String          // уже по-русски
    var items: [CleanItem] = []
    var bytes: Int64 = 0
    var isSkipped: Bool = false
    var note: String = ""
}

struct CleanItem: Identifiable {
    let id = UUID()
    let path: String
    let bytes: Int64
}
