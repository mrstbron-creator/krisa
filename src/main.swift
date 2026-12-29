import AppKit
import Darwin

// MARK: - Боковая панель

final class SidebarRow: NSView {
    var onSelect: (() -> Void)?
    private let title: String
    private var selected = false

    init(title: String, symbol: String) {
        self.title = title
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 36).isActive = true
        let gesture = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(gesture)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setSelected(_ value: Bool) {
        selected = value
        needsDisplay = true
    }

    @objc private func tapped() { onSelect?() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    // Бумажная кнопка с тенью; активная — жёлтая.
    override func draw(_ dirtyRect: NSRect) {
        let rect = NSRect(x: 2, y: 4, width: bounds.width - 4, height: bounds.height - 8)

        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: rect.offsetBy(dx: 3, dy: -3), xRadius: 2, yRadius: 2).fill()

        (selected ? Palette.yellow : Palette.paper).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()

        Palette.ink.setStroke()
        let border = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
        border.lineWidth = 1.2
        border.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .heavy),
            .foregroundColor: Palette.ink,
            .kern: 0.6
        ]
        let text = title.uppercased() as NSString
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: rect.minX + 12, y: rect.midY - size.height / 2), withAttributes: attrs)
    }
}

// MARK: - Корневой контроллер

enum Screen {
    case overview, processes, autostart, clean, apps, disks, disk, history, about
}

final class RootViewController: NSViewController {
    private let model = AppModel()
    private let contentHolder = NSView()
    private var sidebarRows: [Screen: SidebarRow] = [:]
    private var current: ScreenView?
    private var currentKind: Screen = .overview
    private var updateBadge: NSView?
    private var sidebarFooter: NSView?

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1080, height: 720))
        root.wantsLayer = true
        root.layer?.backgroundColor = Palette.ink.cgColor
        view = root

        let sidebar = NSView()
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = Palette.ink.cgColor
        sidebar.translatesAutoresizingMaskIntoConstraints = false

        let logo = LogoView()
        logo.translatesAutoresizingMaskIntoConstraints = false

        let items: [(Screen, String, String)] = [
            (.overview, "Обзор", "speedometer"),
            (.processes, "Процессы", "bolt.fill"),
            (.autostart, "Автозапуск", "power"),
            (.clean, "Очистка", "sparkles"),
            (.apps, "Приложения", "square.grid.2x2"),
            (.disks, "Диски", "externaldrive"),
            (.disk, "Место", "internaldrive"),
            (.history, "Журнал", "clock.arrow.circlepath"),
            (.about, "О программе", "info.circle")
        ]

        var rows: [NSView] = []
        for (kind, title, symbol) in items {
            let row = SidebarRow(title: title, symbol: symbol)
            row.onSelect = { [weak self] in self?.select(kind) }
            sidebarRows[kind] = row
            rows.append(row)
        }

        let statusLabel = makeLabel("Движок Крысы \(Engine.version)",
                                    font: .systemFont(ofSize: 10.5), color: Palette.cream.withAlphaComponent(0.45))
        let footer = vstack([statusLabel], spacing: 0)
        sidebarFooter = footer

        let sidebarStack = vstack([logo] + rows + [spacer(), footer], spacing: 4)
        sidebar.addSubview(sidebarStack)
        NSLayoutConstraint.activate([
            sidebarStack.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 26),
            sidebarStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 10),
            sidebarStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10),
            sidebarStack.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -14)
        ])
        for row in rows {
            row.widthAnchor.constraint(equalTo: sidebarStack.widthAnchor).isActive = true
        }

        contentHolder.translatesAutoresizingMaskIntoConstraints = false
        let divider = DashedDivider()
        divider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebar)
        root.addSubview(divider)
        root.addSubview(contentHolder)
        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 212),

            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 4),

            contentHolder.widthAnchor.constraint(greaterThanOrEqualToConstant: 868),
            contentHolder.topAnchor.constraint(equalTo: root.topAnchor),
            contentHolder.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            contentHolder.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentHolder.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        model.onChange = { [weak self] in
            self?.current?.render()
        }

        NotificationCenter.default.addObserver(self, selector: #selector(updateBecameAvailable(_:)),
                                               name: .krisaUpdateAvailable, object: nil)
        if let info = (NSApp.delegate as? AppDelegate)?.availableUpdate {
            showUpdateBadge(info)
        }

        let initial: Screen
        switch ProcessInfo.processInfo.environment["KRISA_SCREEN"] ?? "" {
        case "clean": initial = .clean
        case "processes": initial = .processes
        case "autostart": initial = .autostart
        case "apps": initial = .apps
        case "disks": initial = .disks
        case "disk": initial = .disk
        case "history": initial = .history
        case "about": initial = .about
        default: initial = .overview
        }
        select(initial)
        if ProcessInfo.processInfo.environment["KRISA_AUTOPREVIEW"] == "1" {
            model.loadPreview()
        }
    }

    // MARK: - Плашка обновления

    @objc private func updateBecameAvailable(_ note: Notification) {
        guard let info = note.object as? UpdateInfo else { return }
        showUpdateBadge(info)
    }

    private func showUpdateBadge(_ info: UpdateInfo) {
        updateBadge?.removeFromSuperview()
        let badge = UpdateBadge(version: info.version) {
            (NSApp.delegate as? AppDelegate)?.presentAvailableUpdate()
        }
        view.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            badge.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18)
        ])
        updateBadge = badge
        // Плашка закрывает нижний угол боковой панели — подпись на время прячем.
        sidebarFooter?.isHidden = true
    }

    private func select(_ kind: Screen) {
        currentKind = kind
        for (key, row) in sidebarRows {
            row.setSelected(key == kind)
        }

        current?.removeFromSuperview()
        let screen: ScreenView
        switch kind {
        case .overview: screen = OverviewScreen(model: model)
        case .processes: screen = ProcessesScreen(model: model)
        case .autostart: screen = AutostartScreen(model: model)
        case .clean: screen = CleanScreen(model: model)
        case .apps: screen = AppsScreen(model: model)
        case .disks: screen = DisksScreen(model: model)
        case .disk: screen = DiskScreen(model: model)
        case .history: screen = HistoryScreen(model: model)
        case .about: screen = AboutScreen(model: model)
        }
        contentHolder.addSubview(screen)
        NSLayoutConstraint.activate([
            screen.topAnchor.constraint(equalTo: contentHolder.topAnchor),
            screen.leadingAnchor.constraint(equalTo: contentHolder.leadingAnchor),
            screen.trailingAnchor.constraint(equalTo: contentHolder.trailingAnchor),
            screen.bottomAnchor.constraint(equalTo: contentHolder.bottomAnchor)
        ])
        current = screen
        screen.render()

        switch kind {
        case .overview: model.loadStatus()
        case .apps: model.loadApps()
        case .disks: model.loadVolumes()
        case .disk: model.loadDisk()
        case .history: model.loadHistory()
        default: break
        }
    }
}

// MARK: - Запуск

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var updating = false
    /// Последняя найденная версия, о которой сообщили плашкой.
    var availableUpdate: UpdateInfo?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let rect = NSRect(x: 140, y: 180, width: 1080, height: 720)
        window = NSWindow(contentRect: rect,
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered,
                          defer: false)
        window.title = "Крыса"
        window.minSize = NSSize(width: 940, height: 640)
        window.contentViewController = RootViewController()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        window.setContentSize(NSSize(width: 1080, height: 720))
        window.center()
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Palette.ink
        NSApp.activate(ignoringOtherApps: true)

        // Проверка обновлений при запуске — молча, без ошибок при отсутствии сети.
        if ProcessInfo.processInfo.environment["KRISA_NO_UPDATE_CHECK"] != "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.checkForUpdates(silent: true)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // MARK: - Обновления

    func checkForUpdates(silent: Bool) {
        Updater.check { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let info?):
                    self.availableUpdate = info
                    NotificationCenter.default.post(name: .krisaUpdateAvailable, object: info)
                case .success(nil):
                    if !silent {
                        self.showInfo("Обновлений нет",
                                      "Установлена последняя версия: \(Updater.currentVersion).")
                    }
                case .failure(let error):
                    if !silent {
                        self.showInfo("Не удалось проверить обновления", error.localizedDescription)
                    }
                }
            }
        }
    }

    /// Нажатие на плашку в углу: показать окно с выбором действия.
    func presentAvailableUpdate() {
        guard let info = availableUpdate else { return }
        presentUpdate(info)
    }

    private func presentUpdate(_ info: UpdateInfo) {
        let alert = NSAlert()
        alert.messageText = "Доступно обновление «Крысы» \(info.version)"
        var text = "Установлена версия \(Updater.currentVersion), доступна \(info.version)."
        let notes = info.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            text += "\n\n" + (notes.count > 700 ? String(notes.prefix(700)) + "…" : notes)
        }
        alert.informativeText = text
        alert.addButton(withTitle: "Обновить")
        alert.addButton(withTitle: "Позже")
        if info.pageURL != nil {
            alert.addButton(withTitle: "Страница релиза")
        }
        NSApp.activate(ignoringOtherApps: true)

        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            if response == .alertFirstButtonReturn {
                self.startUpdate(info)
            } else if response == .alertThirdButtonReturn, let page = info.pageURL {
                NSWorkspace.shared.open(page)
            }
        }
    }

    private func startUpdate(_ info: UpdateInfo) {
        guard !updating else { return }
        updating = true
        Updater.download(info) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .failure(let error):
                    self.updating = false
                    self.showInfo("Не удалось обновить", error.localizedDescription)
                case .success(let newApp):
                    let alert = NSAlert()
                    alert.messageText = "Обновление \(info.version) загружено"
                    alert.informativeText = "Перезапустить «Крысу» сейчас?"
                    alert.addButton(withTitle: "Перезапустить")
                    alert.addButton(withTitle: "Позже")
                    alert.beginSheetModal(for: self.window) { response in
                        if response == .alertFirstButtonReturn {
                            do {
                                try Updater.installAndRestart(newApp: newApp)
                                NSApp.terminate(nil)
                            } catch {
                                self.updating = false
                                self.showInfo("Не удалось установить", error.localizedDescription)
                            }
                        } else {
                            self.updating = false
                        }
                    }
                }
            }
        }
    }

    private func showInfo(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "Хорошо")
        NSApp.activate(ignoringOtherApps: true)
        alert.beginSheetModal(for: window)
    }
}

// MARK: - CLI: охота за следами (без запуска интерфейса)

if CommandLine.arguments.contains("--hunt") {
    exit(TraceHuntCLI.run(Array(CommandLine.arguments.dropFirst())))
}

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.regular)
application.run()
