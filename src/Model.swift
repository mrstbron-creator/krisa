import Foundation
import AppKit

// MARK: - Состояние приложения

final class AppModel {
    var onChange: (() -> Void)?

    // Обзор
    var status: StatusSnapshot?
    var statusError: String?
    var statusLoading = false
    var lastUpdate: Date?
    var processSnapshot: [ProcInfo] = []

    // Очистка
    enum CleanState: Equatable { case idle, scanning, ready, cleaning, failed(String) }
    var cleanState: CleanState = .idle
    var sections: [CleanSection] = []
    var cleanTotal: Int64 = 0
    var cleanCount = 0
    var cleanProgressTitle = ""
    var cleanResult: (freed: Int64, items: Int)?

    // Диск
    var disk: DiskReport?
    var diskPath = NSHomeDirectory()
    var diskLoading = false
    var diskError: String?

    // Журнал
    var history: HistoryReport?
    var historyLoading = false

    // Приложения
    var apps: [AppEntry] = []
    var appsLoading = false

    // Диски
    var volumes: [Volume] = []
    var volumesLoading = false
    var volumesError: String?
    var diskBusyID: String?
    var diskBusyText = ""
    var diskMessage: String?

    func notifyChange() { notify() }

    private func notify() {
        DispatchQueue.main.async { self.onChange?() }
    }

    // MARK: загрузка

    func loadStatus() {
        guard !statusLoading else { return }
        statusLoading = true
        notify()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { DispatchQueue.main.async { self.statusLoading = false; self.notify() } }
            let snapshot = Engine.statusSnapshot()
            let procs = Processes.snapshot()
            DispatchQueue.main.async {
                self.processSnapshot = procs
                self.status = snapshot
                self.statusError = nil
                self.lastUpdate = Date()
                self.notify()
            }
        }
    }

    func loadPreview() {
        cleanState = .scanning
        cleanResult = nil
        notify()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Engine.scanClean()
            DispatchQueue.main.async {
                self.sections = result.sections
                self.cleanTotal = result.total
                self.cleanCount = result.count
                self.cleanState = .ready
                self.notify()
            }
        }
    }

    func runClean() {
        cleanState = .cleaning
        cleanProgressTitle = "Подготовка"
        notify()
        DispatchQueue.global(qos: .userInitiated).async {
            let sections = self.sections
            let result = (try? Engine.clean(sections) { [weak self] title in
                DispatchQueue.main.async {
                    self?.cleanProgressTitle = title
                    self?.notify()
                }
            }) ?? (freed: Int64(0), items: 0)
            DispatchQueue.main.async {
                self.cleanResult = result
                self.cleanState = .idle
                self.sections = []
                self.cleanTotal = 0
                self.cleanCount = 0
                self.notify()
                self.loadStatus()
            }
        }
    }

    func loadDisk(_ path: String? = nil) {
        let target = path ?? diskPath
        diskPath = target
        diskLoading = true
        notify()
        DispatchQueue.global(qos: .userInitiated).async {
            let report = Engine.analyze(path: target)
            DispatchQueue.main.async {
                self.disk = report
                self.diskError = nil
                self.diskLoading = false
                self.notify()
            }
        }
    }

    func loadApps() {
        guard !appsLoading else { return }
        appsLoading = true
        notify()
        DispatchQueue.global(qos: .userInitiated).async {
            let list = Apps.list()
            DispatchQueue.main.async {
                self.apps = list
                self.appsLoading = false
                self.notify()
            }

            // Размеры найденных обходом — одним пакетом, чтобы не перерисовывать сто раз.
            if list.contains(where: { $0.bytes == 0 }) {
                var filled = list
                for index in filled.indices where filled[index].bytes == 0 {
                    let entry = filled[index]
                    let size = Leftovers.sizeOf(entry.path)
                    filled[index] = AppEntry(id: entry.id, name: entry.name, bundleID: entry.bundleID,
                                             path: entry.path, source: entry.source,
                                             uninstallName: entry.uninstallName, bytes: size)
                }
                DispatchQueue.main.async {
                    guard self.apps.map({ $0.id }) == filled.map({ $0.id }) else { return }
                    self.apps = filled
                    self.notify()
                }
            }
        }
    }

    func loadVolumes() {
        guard !volumesLoading else { return }
        volumesLoading = true
        notify()
        DispatchQueue.global(qos: .userInitiated).async {
            let list = Disks.list()
            DispatchQueue.main.async {
                self.volumes = list
                self.volumesLoading = false
                self.notify()
            }
            // Размер Корзины тома считаем в фоне: обход большого диска не должен ждать интерфейс.
            for (index, volume) in list.enumerated() {
                let trash = Disks.trashSize(for: volume.mountPath)
                guard trash > 0 else { continue }
                DispatchQueue.main.async {
                    guard index < self.volumes.count, self.volumes[index].id == volume.id else { return }
                    var updated = self.volumes[index]
                    updated = Volume(id: updated.id, name: updated.name, mountPath: updated.mountPath,
                                     device: updated.device, fileSystem: updated.fileSystem,
                                     total: updated.total, free: updated.free,
                                     isInternal: updated.isInternal, isRemovable: updated.isRemovable,
                                     isEjectable: updated.isEjectable, isReadOnly: updated.isReadOnly,
                                     bus: updated.bus, isVirtual: updated.isVirtual,
                                     trashBytes: trash)
                    self.volumes[index] = updated
                    self.notify()
                }
            }
        }
    }

    func cleanVolume(_ volume: Volume) {
        diskBusyID = volume.id
        diskBusyText = "Очищаю «\(volume.name)»…"
        diskMessage = nil
        notify()

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let result = try Disks.clean(volume: volume) { step in
                    DispatchQueue.main.async {
                        self.diskBusyText = "\(step) · «\(volume.name)»"
                        self.notify()
                    }
                }
                DispatchQueue.main.async {
                    self.diskBusyID = nil
                    self.diskMessage = "«\(volume.name)»: освобождено \(Sizes.human(result.freed)), удалено \(objectsLabel(result.items))."
                    self.notify()
                    self.loadVolumes()
                }
            } catch {
                DispatchQueue.main.async {
                    self.diskBusyID = nil
                    self.diskMessage = "Не удалось очистить «\(volume.name)»: \(error.localizedDescription)"
                    self.notify()
                    self.loadVolumes()
                }
            }
        }
    }

    func loadHistory() {
        guard !historyLoading else { return }
        historyLoading = true
        notify()
        DispatchQueue.global(qos: .userInitiated).async {
            let report = Engine.history()
            DispatchQueue.main.async {
                self.history = report
                self.historyLoading = false
                self.notify()
            }
        }
    }
}
