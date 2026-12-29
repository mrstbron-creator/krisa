import Foundation
import AppKit

// MARK: - Том на диске

struct Volume: Identifiable {
    let id: String              // путь монтирования
    let name: String
    let mountPath: String
    let device: String          // disk6s3
    let fileSystem: String      // «HFS+», «APFS», «ExFAT»
    let total: Int64
    let free: Int64
    let isInternal: Bool
    let isRemovable: Bool
    let isEjectable: Bool
    let isReadOnly: Bool
    let bus: String             // USB, SATA, Virtual
    let isVirtual: Bool
    let trashBytes: Int64

    var used: Int64 { max(total - free, 0) }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    var canClean: Bool { !isReadOnly && !isInternal }
}

// MARK: - Работа с дисками

enum Disks {


    // MARK: список

    static func list() -> [Volume] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsReadOnlyKey,
            .volumeIsBrowsableKey
        ]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys),
            options: [.skipHiddenVolumes]
        ) ?? []

        var volumes: [Volume] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            guard values.volumeIsBrowsable != false else { continue }

            let info = info(for: url.path)
            let name = (info["VolumeName"] as? String) ?? values.volumeName ?? url.lastPathComponent
            var total = (info["TotalSize"] as? NSNumber)?.int64Value
                ?? Int64(values.volumeTotalCapacity ?? 0)
            var free = (info["FreeSpace"] as? NSNumber)?.int64Value
                ?? Int64(values.volumeAvailableCapacity ?? 0)
            // У системного тома свободное место принадлежит контейнеру APFS,
            // а не самому снимку: берём цифру из файловой системы.
            if url.path == "/" {
                let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/")
                if let size = (attrs?[.systemSize] as? NSNumber)?.int64Value, size > 0 { total = size }
                if let size = (attrs?[.systemFreeSize] as? NSNumber)?.int64Value { free = size }
            }
            let fs = (info["FilesystemName"] as? String)
                ?? (info["Content"] as? String)
                ?? "—"

            volumes.append(Volume(
                id: url.path,
                name: name.isEmpty ? url.lastPathComponent : name,
                mountPath: url.path,
                device: (info["DeviceIdentifier"] as? String) ?? "—",
                fileSystem: shortFS(fs),
                total: total,
                free: free,
                isInternal: (info["Internal"] as? Bool) ?? (values.volumeIsInternal ?? false),
                isRemovable: (info["Removable"] as? Bool) ?? (values.volumeIsRemovable ?? false),
                isEjectable: (info["Ejectable"] as? Bool) ?? false,
                isReadOnly: (info["ReadOnlyVolume"] as? Bool) ?? (values.volumeIsReadOnly ?? false),
                bus: (info["BusProtocol"] as? String) ?? "—",
                isVirtual: (info["VirtualOrPhysical"] as? String) == "Virtual",
                trashBytes: 0
            ))
        }

        return volumes.sorted { lhs, rhs in
            if lhs.isInternal != rhs.isInternal { return !lhs.isInternal }
            return lhs.name.localizedCompare(rhs.name) == .orderedAscending
        }
    }

    static func info(for path: String) -> [String: Any] {
        let (code, data) = runRaw("/usr/sbin/diskutil", ["info", "-plist", path])
        guard code == 0 else { return [:] }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] ?? [:]
    }

    private static func shortFS(_ raw: String) -> String {
        switch raw {
        case "Journaled HFS+", "Apple_HFS": return "HFS+"
        case "APFS", "Apple_APFS": return "APFS"
        case "ExFAT", "Microsoft Basic Data": return "ExFAT"
        case "MS-DOS FAT32", "MS-DOS": return "FAT32"
        case "Apple_APFS_ISC", "Apple_APFS_Recovery": return "APFS"
        default: return raw
        }
    }

    /// Размер Корзины этого тома (в ней лежит мусор, который можно освободить).
    static func trashSize(for mount: String) -> Int64 {
        let trash = mount.hasSuffix("/") ? mount + ".Trashes" : mount + "/.Trashes"
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: trash),
            includingPropertiesForKeys: [.fileSizeKey, .totalFileAllocatedSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }

    // MARK: очистка

    /// Очистка тома: служебные файлы в корне и Корзина этого тома. Без внешних утилит.
    static func clean(volume: Volume, progress: @escaping (String) -> Void) throws -> (freed: Int64, items: Int) {
        let before = volume.free
        progress("Служебные файлы")
        let fm = FileManager.default
        try? fm.removeItem(atPath: volume.mountPath + "/.TemporaryItems")
        try? fm.removeItem(atPath: volume.mountPath + "/.DS_Store")

        progress("Корзина тома")
        let removed = emptyTrash(of: volume)

        let after = freeSpace(at: volume.mountPath)
        let freed = max(after - before, 0)
        return (freed, removed)
    }

    private static func emptyTrash(of volume: Volume) -> Int {
        let trash = volume.mountPath + "/.Trashes"
        guard let users = try? FileManager.default.contentsOfDirectory(atPath: trash) else { return 0 }
        var removed = 0
        for user in users {
            let userTrash = trash + "/" + user
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: userTrash) else { continue }
            for item in items {
                let path = userTrash + "/" + item
                if (try? FileManager.default.removeItem(atPath: path)) != nil {
                    removed += 1
                }
            }
        }
        return removed
    }

    static func freeSpace(at path: String) -> Int64 {
        let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path)
        return (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: вспомогательное

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func runRaw(_ path: String, _ args: [String]) -> (Int32, Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, Data()) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}
