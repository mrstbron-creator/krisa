import AppKit

final class ProcessesScreen: ScreenView {
    private var items: [ProcInfo] = []        // в стабильном порядке
    private var order: [String] = []
    private var loading = false
    private var showSystem = false
    private var note: String?
    private var timer: Timer?
    private var started = false
    private var busy = false

    private func key(_ p: ProcInfo) -> String { "\(p.pid)|\(p.started)|\(p.path)" }

    /// Порядок плиток фиксируется при первом снимке и больше не меняется:
    /// существующие процессы остаются на своих местах, новые добавляются в конец.
    private func apply(_ snapshot: [ProcInfo]) {
        if order.isEmpty {
            let sorted = snapshot.sorted { $0.cpu > $1.cpu }
            order = sorted.map(key)
            items = sorted
            return
        }
        var byKey: [String: ProcInfo] = [:]
        for process in snapshot { byKey[key(process)] = process }

        var newOrder = order.filter { byKey[$0] != nil }
        let known = Set(newOrder)
        let fresh = snapshot.filter { !known.contains(key($0)) }.sorted { $0.cpu > $1.cpu }
        newOrder += fresh.map(key)
        order = newOrder
        items = newOrder.compactMap { byKey[$0] }
    }

    override func render() {
        if !started { started = true; DispatchQueue.main.async { self.reload() } }

        let refresh = PillButton(title: "Обновить", kind: .secondary, target: self, action: #selector(reload))
        let toggle = PillButton(title: showSystem ? "Скрыть системные" : "Показать системные macOS",
                                kind: .secondary, target: self, action: #selector(toggleSystem))

        let thirdParty = items.filter { !$0.isSystem }
        let system = items.filter { $0.isSystem }
        let totalCPU = Int(thirdParty.reduce(0.0) { $0 + $1.cpu }.rounded())
        let badge = CircleBadgeView(percent: totalCPU)

        install(header: PageHeader(
            title: "Кто жрёт проц?!",
            subtitle: "Процессы · подпись, признаки, завершение и удаление программ",
            trailing: [spacer(), badge, toggle, refresh]
        ))

        var content: [NSView] = []
        content.append(CardView(title: "Как читать", content: [
            makeLabel("Плитки стоят на своих местах и не переставляются: меняются только проценты. «Без доверенной подписи» — не приговор: так выглядят и самодельные программы, и Homebrew. Пометки вроде «похоже на майнер» — повод присмотреться, а не диагноз. Это не антивирус.",
                      font: .systemFont(ofSize: 12), color: .secondaryLabelColor, lines: 3)
        ]))

        if let note {
            content.append(NoticeCard(text: note))
        }

        if loading && items.isEmpty {
            content.append(CardView(title: "Смотрю процессы", content: [
                makeLabel("Секунду…", font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor)
            ]))
        }

        let shown = showSystem ? system : thirdParty

        content.append(CardView(title: "Сейчас", content: [
            hstack([
                makeLabel("\(thirdParty.count)", font: .monospacedDigitSystemFont(ofSize: 26, weight: .semibold), color: .labelColor),
                makeLabel("сторонних", font: .systemFont(ofSize: 12), color: .secondaryLabelColor),
                spacer(),
                makeLabel("\(system.count)", font: .monospacedDigitSystemFont(ofSize: 26, weight: .semibold), color: .labelColor),
                makeLabel("системных macOS", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
            ])
        ]))

        if shown.isEmpty {
            content.append(CardView(title: "Пусто", content: [
                makeLabel("Процессов в этой группе нет.", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
            ]))
        }

        for process in shown.prefix(120) {
            content.append(card(process))
        }
        if shown.count > 120 {
            content.append(CardView(title: "Показаны не все", content: [
                makeLabel("Всего \(shown.count) процессов, показаны первые 120 в установленном порядке.",
                          font: .systemFont(ofSize: 12), color: .secondaryLabelColor, lines: 2)
            ]))
        }

        scroll.setContent(content)
        startTimer()
    }

    private func card(_ p: ProcInfo) -> NSView {
        let name = makeLabel(p.name, font: .systemFont(ofSize: 13.5, weight: .medium), color: .labelColor)
        let cpu = makeLabel(String(format: "%.1f %%", p.cpu),
                            font: .monospacedDigitSystemFont(ofSize: 14, weight: .semibold),
                            color: p.cpu > 50 ? .systemRed : .labelColor)
        cpu.alignment = .right
        cpu.widthAnchor.constraint(equalToConstant: 74).isActive = true

        let trustColor: NSColor
        switch p.trust {
        case .apple: trustColor = .secondaryLabelColor
        case .signed: trustColor = .systemGreen
        case .unsigned: trustColor = .systemOrange
        }
        let trust = makeLabel(p.trust.rawValue, font: .systemFont(ofSize: 11, weight: .medium), color: trustColor)

        let top = hstack([name, spacer(), cpu])

        let info = makeLabel("PID \(p.pid) · \(p.uid == 0 ? "root" : "пользователь") · \(p.memMB) МБ · \(p.isSystem ? "macOS" : "сторонний")",
                             font: .systemFont(ofSize: 11), color: .secondaryLabelColor)

        let path = makeLabel(p.path, font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor)
        path.lineBreakMode = .byTruncatingMiddle

        let warnList = Suspicious.warnings(path: p.path, command: p.command)
        var views: [NSView] = [top, info, trust, path]
        if Suspicious.isInterpreter(p.path), !p.command.isEmpty {
            let cmd = makeLabel(p.command, font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor, lines: 2)
            views.append(cmd)
        }
        if !warnList.isEmpty {
            views.append(makeLabel("Признаки: " + warnList.joined(separator: ", "),
                                   font: .systemFont(ofSize: 11, weight: .medium), color: .systemOrange, lines: 2))
        }
        views.append(makeLabel(Processes.describe(p), font: .systemFont(ofSize: 11), color: .secondaryLabelColor, lines: 2))

        // Кнопки: завершение — всегда (если можно), удаление программы — если процесс из приложения.
        var buttons: [NSView] = []
        let kill = PillButton(title: p.canKill ? "Завершить" : "УБИТЬ!!!", kind: .secondary,
                              target: self, action: #selector(killTapped(_:)))
        kill.tag = Int(p.pid)
        kill.isEnabled = !p.isUnkillable && !busy
        buttons.append(kill)

        if let appPath = Apps.appBundlePath(for: p) {
            let remove = PillButton(title: "Удалить программу…", kind: .secondary, target: self, action: #selector(deleteTapped(_:)))
            remove.tag = Int(p.pid)
            remove.isEnabled = !busy
            buttons.append(remove)
            let appName = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
            views.append(makeLabel("Приложение: \(appName) — можно удалить вместе со следами.",
                                   font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor))
        }
        views.append(hstack(buttons + [spacer()], spacing: 8))

        if !p.canKill {
            let reason: String
            if p.isUnkillable {
                reason = "Часть ядра macOS — завершить нельзя даже администратору."
            } else if p.isSystem {
                reason = "Системный процесс — кнопка запросит пароль администратора. Это может закрыть сеанс."
            } else if p.uid != getuid() {
                reason = "Процесс другого пользователя — кнопка запросит пароль администратора."
            } else {
                reason = "Этот процесс защищён — кнопка запросит права администратора."
            }
            views.append(makeLabel(reason, font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor))
        }
        return CardView(title: p.isSystem ? "Система macOS" : "Сторонний", content: views, danger: !warnList.isEmpty)
    }

    // MARK: обновление и таймер

    @objc private func reload() {
        guard !loading else { return }
        loading = true
        if items.isEmpty { render() }
        DispatchQueue.global(qos: .userInitiated).async {
            let snapshot = Processes.snapshot()
            DispatchQueue.main.async {
                self.apply(snapshot)
                self.loading = false
                self.render()
            }
        }
    }

    @objc private func toggleSystem() {
        showSystem.toggle()
        render()
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.window == nil { self.timer?.invalidate(); self.timer = nil; return }
            self.reload()
        }
    }

    deinit { timer?.invalidate() }

    // MARK: завершение

    @objc private func killTapped(_ sender: NSButton) {
        guard let target = items.first(where: { Int($0.pid) == sender.tag }), !target.isUnkillable else { return }

        let alert = NSAlert()
        if target.canKill {
            alert.messageText = "Завершить «\(target.name)»?"
            alert.informativeText = "Будут завершены процесс и его дочерние процессы, запущенные от вашего имени. Несохранённые данные могут пропасть."
            alert.addButton(withTitle: "Завершить мягко")
            alert.addButton(withTitle: "Принудительно")
            alert.addButton(withTitle: "Отмена")
            alert.alertStyle = .warning
            NSApp.activate(ignoringOtherApps: true)

            let response = alert.runModal()
            guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
            let signal: Int32 = response == .alertFirstButtonReturn ? SIGTERM : SIGKILL
            let snapshot = target

            DispatchQueue.global(qos: .userInitiated).async {
                let error = Processes.terminate(snapshot, signal: signal)
                DispatchQueue.main.async {
                    self.note = error ?? "«\(target.name)»: запрошено завершение (PID \(target.pid))."
                    self.reload()
                }
            }
        } else {
            alert.messageText = "УБИТЬ «\(target.name)» с правами администратора?"
            alert.informativeText = "Системный или чужой процесс. Потребуется пароль администратора. Внимание: завершение системных процессов может закрыть сеанс или перезагрузить Mac. Несохранённые данные могут пропасть."
            alert.addButton(withTitle: "УБИТЬ!!!")
            alert.addButton(withTitle: "Отмена")
            alert.alertStyle = .critical
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let snapshot = target
            DispatchQueue.global(qos: .userInitiated).async {
                let error = Processes.terminateWithAdmin(snapshot)
                DispatchQueue.main.async {
                    self.note = error ?? "«\(target.name)»: убит с правами администратора (PID \(target.pid))."
                    self.reload()
                }
            }
        }
    }

    // MARK: полное удаление программы

    @objc private func deleteTapped(_ sender: NSButton) {
        guard let process = items.first(where: { Int($0.pid) == sender.tag }),
              let appPath = Apps.appBundlePath(for: process) else { return }
        let appName = (appPath as NSString).lastPathComponent

        let alert = NSAlert()
        alert.messageText = "Удалить «\(appName)» полностью?"
        var text = "Приложение будет остановлено. Будут удалены его файлы, личные данные, найденные следы и элементы автозапуска, которые его запускают."
        text += "\n\n«Удалить навсегда» — без Корзины. «В Корзину» — файлы можно будет вернуть."
        alert.informativeText = text
        alert.addButton(withTitle: "Удалить навсегда")
        alert.addButton(withTitle: "В Корзину")
        alert.addButton(withTitle: "Отмена")
        alert.alertStyle = .critical
        NSApp.activate(ignoringOtherApps: true)

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
        let permanent = response == .alertFirstButtonReturn

        busy = true
        note = "Удаляю «\(appName)»…"
        render()

        let target = appPath
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Apps.removeProgram(appPath: target, permanent: permanent) { step in
                DispatchQueue.main.async { self.note = step }
            }

            DispatchQueue.main.async {
                self.busy = false
                var text = "«\(result.appName)»: удалено \(objectsLabel(result.removed)), освобождено \(Sizes.human(result.freed))."
                if result.stopped > 0 { text += " Остановлено процессов: \(result.stopped)." }
                if !result.failures.isEmpty {
                    text += " Не удалось: \(result.failures.count) — нужен пароль администратора или файл защищён системой."
                }
                self.note = text
                self.reload()
            }
        }
    }
}
