import AppKit

// MARK: - Очистка

final class CleanScreen: ScreenView {
    private var checkButton: PillButton?
    private var cleanButton: PillButton?

    override func render() {
        let state = model.cleanState
        let check = PillButton(title: "Проверить", kind: .secondary, target: self, action: #selector(check))
        let wipe = PillButton(title: "Очистить", kind: .primary, target: self, action: #selector(clean))
        wipe.isEnabled = (state == .ready && model.cleanTotal > 0)
        wipe.isHidden = (state != .ready)
        check.isEnabled = (state != .scanning && state != .cleaning)
        checkButton = check
        cleanButton = wipe

        install(header: PageHeader(
            title: "Очистка",
            subtitle: "Кэши, журналы и временные файлы, которые система создаст заново",
            trailing: [spacer(), check, wipe]
        ))

        var content: [NSView] = []
        switch state {
        case .idle:
            if let result = model.cleanResult {
                content.append(resultCard(result))
            }
            content.append(introCard())
        case .scanning:
            content.append(busyCard(text: "Изучаю, что можно удалить…"))
        case .cleaning:
            content.append(busyCard(text: "Сейчас: \(model.cleanProgressTitle)"))
        case .failed(let message):
            content.append(ErrorCard(text: message))
            content.append(introCard())
        case .ready:
            content.append(summaryCard())
            for section in model.sections {
                content.append(SectionCardView(section: section))
            }
            content.append(makeLabel("Удаление необратимо. Если что-то понадобится — программы создадут файлы заново при следующем запуске.",
                                     font: .systemFont(ofSize: 11), color: .tertiaryLabelColor, lines: 2))
        }
        scroll.setContent(content)
    }

    @objc private func check() { model.loadPreview() }

    @objc private func clean() {
        let alert = NSAlert()
        alert.messageText = "Удалить лишнее?"
        alert.informativeText = "Будет освобождено около \(Sizes.human(model.cleanTotal)) в \(model.sections.count) разделах. Действие необратимо."
        alert.addButton(withTitle: "Очистить")
        alert.addButton(withTitle: "Отмена")
        alert.alertStyle = .warning
        if alert.runModal() == .alertFirstButtonReturn {
            model.runClean()
        }
    }

    private func introCard() -> NSView {
        CardView(title: "Как это работает", content: [
            makeLabel("Крыса удаляет только то, что безопасно пересоздаётся: кэши программ, старые журналы, временные файлы и остатки уже удалённых приложений.",
                      font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor, lines: 3),
            makeLabel("Сначала нажмите «Проверить» — вы увидите список и объём до удаления. Системные кэши пропускаются: для них нужен пароль администратора, а Крыса работает без него.",
                      font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor, lines: 3)
        ])
    }

    private func summaryCard() -> NSView {
        CardView(title: "Можно освободить", content: [
            hstack([
                makeLabel(Sizes.human(model.cleanTotal),
                          font: .monospacedDigitSystemFont(ofSize: 40, weight: .semibold), color: .labelColor),
                makeLabel("· " + objectsLabel(model.cleanCount), font: .systemFont(ofSize: 13),
                          color: .secondaryLabelColor),
                spacer()
            ])
        ])
    }

    private func busyCard(text: String) -> NSView {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.widthAnchor.constraint(equalToConstant: 16).isActive = true
        spinner.heightAnchor.constraint(equalToConstant: 16).isActive = true

        return CardView(title: "Работаю", content: [
            hstack([spinner, makeLabel(text, font: .systemFont(ofSize: 12.5), color: .labelColor), spacer()])
        ])
    }

    private func resultCard(_ result: (freed: Int64, items: Int)) -> NSView {
        CardView(title: "Готово", content: [
            hstack([
                makeLabel(Sizes.human(result.freed),
                          font: .monospacedDigitSystemFont(ofSize: 36, weight: .semibold), color: .labelColor),
                makeLabel("освобождено", font: .systemFont(ofSize: 13), color: .secondaryLabelColor),
                spacer()
            ]),
            MetricRow(label: "Удалено", value: objectsLabel(result.items))
        ])
    }
}

// MARK: - Карточка раздела со списком путей

final class SectionCardView: NSView {
    private let pathsStack: NSStackView
    private let toggle: NSButton

    init(section: CleanSection) {
        pathsStack = NSStackView()
        toggle = NSButton(title: "Показать пути", target: nil, action: nil)

        super.init(frame: .zero)

        pathsStack.orientation = .vertical
        pathsStack.alignment = .leading
        pathsStack.spacing = 3
        pathsStack.isHidden = true
        pathsStack.translatesAutoresizingMaskIntoConstraints = false

        for item in section.items.prefix(40) {
            let path = makeLabel(item.path, font: Style.mono, color: .secondaryLabelColor)
            path.lineBreakMode = .byTruncatingMiddle
            let size = makeLabel(Sizes.human(item.bytes), font: Style.mono, color: .tertiaryLabelColor)
            let row = hstack([path, spacer(), size])
            pathsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: pathsStack.widthAnchor).isActive = true
        }
        if section.items.count > 40 {
            pathsStack.addArrangedSubview(makeLabel("и ещё \(section.items.count - 40)…",
                                                    font: .systemFont(ofSize: 11), color: .tertiaryLabelColor))
        }

        toggle.isBordered = false
        toggle.alignment = .left
        toggle.font = .systemFont(ofSize: 11)
        toggle.contentTintColor = .secondaryLabelColor
        toggle.target = self
        toggle.action = #selector(togglePaths)
        toggle.translatesAutoresizingMaskIntoConstraints = false

        let size = makeLabel(Sizes.human(section.bytes),
                             font: .monospacedDigitSystemFont(ofSize: 18, weight: .medium), color: .labelColor)

        let card = CardView(title: section.title,
                            subtitle: objectsLabel(section.items.count),
                            content: [size, toggle, pathsStack])
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func togglePaths() {
        pathsStack.isHidden.toggle()
        toggle.title = pathsStack.isHidden ? "Показать пути" : "Скрыть пути"
    }
}

// MARK: - Диск

final class DiskScreen: ScreenView {
    override func render() {
        let choose = PillButton(title: "Выбрать папку", kind: .secondary, target: self, action: #selector(chooseFolder))
        let refresh = PillButton(title: "Обновить", kind: .secondary, target: self, action: #selector(refresh))

        install(header: PageHeader(title: "Диск", subtitle: model.diskPath,
                                   trailing: [spacer(), choose, refresh]))

        var content: [NSView] = []
        if let error = model.diskError {
            content.append(ErrorCard(text: error))
        }

        if model.diskLoading {
            content.append(busyCard())
        } else if let report = model.disk {
            content.append(summary(report))
            let entries = (report.entries ?? []).sorted { $0.bytes > $1.bytes }
            if !entries.isEmpty {
                content.append(entriesCard(entries))
            }
            if let large = report.large_files, !large.isEmpty {
                content.append(largeCard(large))
            }
        }
        scroll.setContent(content)
    }

    @objc private func refresh() { model.loadDisk() }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: model.diskPath)
        panel.prompt = "Выбрать"
        panel.message = "Выберите папку для анализа"
        if panel.runModal() == .OK, let url = panel.url {
            model.loadDisk(url.path)
        }
    }

    private func busyCard() -> NSView {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.widthAnchor.constraint(equalToConstant: 16).isActive = true
        spinner.heightAnchor.constraint(equalToConstant: 16).isActive = true
        return CardView(title: "Считаю размеры", content: [
            hstack([spinner,
                    makeLabel("Это может занять несколько секунд", font: .systemFont(ofSize: 12.5),
                              color: .secondaryLabelColor),
                    spacer()])
        ])
    }

    private func summary(_ report: DiskReport) -> NSView {
        var items: [NSView] = [
            hstack([
                makeLabel(Sizes.human(report.total_size ?? 0),
                          font: .monospacedDigitSystemFont(ofSize: 32, weight: .semibold), color: .labelColor),
                makeLabel("· \(report.total_files ?? 0) файлов", font: .systemFont(ofSize: 13),
                          color: .secondaryLabelColor),
                spacer()
            ])
        ]
        if report.scan_status != "complete" {
            items.append(makeLabel("Часть папок недоступна для чтения — размер может быть неполным.",
                                   font: .systemFont(ofSize: 11), color: .secondaryLabelColor, lines: 2))
        }
        return CardView(title: "Итого", content: items)
    }

    private func entriesCard(_ entries: [DiskReport.Entry]) -> NSView {
        let maxBytes = max(entries.first?.bytes ?? 1, 1)
        var items: [NSView] = []
        for entry in entries {
            items.append(entryRow(entry, maxBytes: maxBytes))
        }
        return CardView(title: "Что занимает место", content: items)
    }

    private func entryRow(_ entry: DiskReport.Entry, maxBytes: Int64) -> NSView {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: entry.is_dir == true ? "folder" : "doc",
                             accessibilityDescription: nil)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 15).isActive = true
        let name = makeLabel(entry.name, font: .systemFont(ofSize: 12.5), color: .labelColor)
        let bar = BarView(height: 3)
        bar.value = Double(entry.bytes) / Double(maxBytes)
        let size = makeLabel(Sizes.human(entry.bytes), font: Style.metric, color: .secondaryLabelColor)
        size.alignment = .right
        size.widthAnchor.constraint(equalToConstant: 80).isActive = true

        let left = vstack([name, bar], spacing: 5)
        left.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = hstack([icon, left, size])

        let container = ClickRow()
        container.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4)
        ])
        left.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        if entry.is_dir == true {
            container.onClick = { [weak self] in
                self?.model.loadDisk(entry.path)
            }
        }
        return container
    }

    private func largeCard(_ files: [DiskReport.Entry]) -> NSView {
        var items: [NSView] = []
        for file in files.prefix(10) {
            let name = makeLabel(file.name, font: .systemFont(ofSize: 12.5), color: .labelColor)
            let size = makeLabel(Sizes.human(file.bytes), font: Style.metric, color: .secondaryLabelColor)
            size.alignment = .right
            items.append(hstack([name, spacer(), size]))
        }
        return CardView(title: "Крупные файлы", content: items)
    }
}

// MARK: - Строка, реагирующая на щелчок

final class ClickRow: NSView {
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        let gesture = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(gesture)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        if onClick != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }

    @objc private func tapped() { onClick?() }
}

// MARK: - Журнал

final class HistoryScreen: ScreenView {
    override func render() {
        let refresh = PillButton(title: "Обновить", kind: .secondary, target: self, action: #selector(refreshTapped))
        install(header: PageHeader(title: "Журнал", subtitle: "Что и когда удалялось", trailing: [spacer(), refresh]))

        var content: [NSView] = []
        if let sessions = model.history?.sessions, !sessions.isEmpty {
            for session in sessions {
                content.append(row(session))
            }
        } else if model.historyLoading {
            content.append(CardView(title: "Читаю журнал", content: [
                makeLabel("Секунду…", font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor)
            ]))
        } else {
            content.append(CardView(title: "Пока пусто", content: [
                makeLabel("Здесь появятся записи после первой очистки.",
                          font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor)
            ]))
        }
        scroll.setContent(content)
    }

    @objc private func refreshTapped() { model.loadHistory() }

    private func row(_ session: HistoryReport.Session) -> NSView {
        let isDryRun = (session.command ?? "").lowercased().contains("dry-run")
        let bytes = Sizes.parse(session.size ?? "")
        let sizeText = (isDryRun ? "≈ " : "") + Sizes.human(bytes)
        let date = HistoryScreen.format(session.started_at)

        let detail = hstack([
            makeLabel(sizeText,
                      font: .monospacedDigitSystemFont(ofSize: 20, weight: .semibold), color: .labelColor),
            makeLabel("· " + objectsLabel(session.items ?? 0), font: .systemFont(ofSize: 12.5),
                      color: .secondaryLabelColor),
            spacer()
        ])
        return CardView(title: operation(session.command), subtitle: date, content: [detail])
    }

    static func format(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let input = DateFormatter()
        input.dateFormat = "yyyy-MM-dd HH:mm:ss"
        input.locale = Locale(identifier: "en_US_POSIX")
        guard let date = input.date(from: raw) else { return raw }
        let output = DateFormatter()
        output.locale = Locale(identifier: "ru_RU")
        output.dateFormat = "d MMMM, HH:mm"
        return output.string(from: date)
    }

    private func operation(_ command: String?) -> String {
        switch (command ?? "").lowercased() {
        case "clean": return "Очистка"
        case "clean-dry-run": return "Проверка (без удаления)"
        case "uninstall": return "Удаление приложения"
        case "optimize": return "Обслуживание"
        case "purge": return "Очистка проектов"
        case "installer": return "Удаление установщиков"
        case "slim": return "Облегчение приложений"
        default: return "Операция"
        }
    }
}

// MARK: - О программе

final class AboutScreen: ScreenView {
    override func render() {
        install(header: PageHeader(title: "О программе", subtitle: "Своя оболочка для macOS · Swift + AppKit"))

        let folderButton = PillButton(title: "Открыть папку программы", kind: .secondary,
                                      target: self, action: #selector(openFolder))
        let logButton = PillButton(title: "Открыть журнал", kind: .secondary,
                                   target: self, action: #selector(openLog))
        let updateButton = PillButton(title: "Проверить обновления", kind: .secondary,
                                      target: self, action: #selector(checkUpdates))

        let content: [NSView] = [
            CardView(title: "Крыса", content: [
                makeLabel("Уход за Mac без терминала: показывает, что занимает место, чистит кэши и ведёт журнал действий.",
                          font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor, lines: 3),
                makeLabel("Крыса — самостоятельная программа: свой движок очистки, поиска следов, процессов и автозапуска на Swift. Внешние утилиты не нужны.",
                          font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor, lines: 4)
            ]),
            CardView(title: "Версия", content: [
                MetricRow(label: "Крыса", value: Updater.currentVersion),
                MetricRow(label: "Сборка", value: Updater.currentBuild),
                makeLabel("Обновления публикуются на GitHub: github.com/\(Updater.repository)/releases",
                          font: .systemFont(ofSize: 11), color: .tertiaryLabelColor, lines: 2)
            ]),
            CardView(title: "Расположение", content: [
                MetricRow(label: "Движок", value: "собственный, Swift"),
                MetricRow(label: "Журнал", value: "~/Library/Logs/krisa/history.jsonl")
            ]),
            CardView(title: "Действия", content: [
                hstack([folderButton, logButton, spacer()]),
                hstack([updateButton, spacer()])
            ])
        ]
        scroll.setContent(content)
    }

    @objc private func openFolder() {
        NSWorkspace.shared.open(Bundle.main.bundleURL.deletingLastPathComponent())
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "\(NSHomeDirectory())/Library/Logs/krisa"))
    }

    @objc private func checkUpdates() {
        (NSApp.delegate as? AppDelegate)?.checkForUpdates(silent: false)
    }
}
