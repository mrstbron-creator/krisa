import Foundation
import AppKit

// MARK: - Объекты входа (Login Items)

struct LoginItem: Identifiable {
    let name: String
    let bundleID: String
    let team: String
    let developer: String
    let type: String
    let enabled: Bool
    let url: String

    var id: String { "\(bundleID)|\(name)|\(url)" }
    var isSystem: Bool { bundleID.hasPrefix("com.apple.") }
    var kindText: String {
        if type.hasPrefix("app") { return "Приложение" }
        if type.hasPrefix("background") { return "Фоновая задача" }
        if type.lowercased().contains("login") { return "Объект входа" }
        return type.components(separatedBy: " ").first ?? type
    }
}

enum LoginItems {

    /// Читает объекты входа через sfltool (без прав администратора, только текущий пользователь).
    static func scan() -> [LoginItem] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sfltool")
        process.arguments = ["dumpbtm"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)

        let chunks = text.components(separatedBy: "Records for UID ")
        let uidPrefix = String(getuid()) + " :"
        guard let section = chunks.first(where: { $0.hasPrefix(uidPrefix) }) else { return [] }

        var records: [[String: String]] = []
        var current: [String: String] = [:]
        for rawLine in section.split(separator: "\n") {
            let line = String(rawLine)
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                if !current.isEmpty { records.append(current) }
                current = [:]
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if ["Name", "Type", "Disposition", "Bundle Identifier", "Team Identifier",
                "Developer Name", "URL", "Parent Identifier"].contains(key) {
                current[key] = value
            }
        }
        if !current.isEmpty { records.append(current) }

        var items: [LoginItem] = []
        for record in records {
            let type = record["Type"] ?? ""
            let isRelevant = type.hasPrefix("app") || type.hasPrefix("background")
            guard isRelevant, record["Parent Identifier"] == nil, let name = record["Name"] else { continue }
            let disposition = record["Disposition"] ?? ""
            let enabled = disposition.contains("enabled") && !disposition.contains("disabled")
            items.append(LoginItem(
                name: name,
                bundleID: record["Bundle Identifier"] ?? "",
                team: record["Team Identifier"] ?? "",
                developer: record["Developer Name"] ?? "",
                type: type,
                enabled: enabled,
                url: record["URL"] ?? ""
            ))
        }
        return items.sorted { lhs, rhs in
            if lhs.isSystem != rhs.isSystem { return !lhs.isSystem }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
