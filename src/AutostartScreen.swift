import AppKit

final class AutostartScreen: ScreenView {
    private var items: [LaunchItem] = []
    private var loading = false
    private var showSystem = false
    private var note: String?
    private var busy = false
    private var started = false
    private var loginItems: [LoginItem] = []

    override func render() {
        if !started { started = true; DispatchQueue.main.async { self.reload() } }
        let refresh = PillButton(title: "Обновить", kind: .secondary, target: self, action: #selector(reload))
        let toggle = PillButton(title: showSystem ? "Скрыть системные" : "Показать системные macOS",
                                kind: .secondary, target: self, action: #selector(toggleSystem))

        install(header: PageHeader(
            title: "Автозапуск",
            subtitle: "Что стартует при входе и загрузке: агенты, демоны, cron",
            trailing: [spacer(), toggle, refresh]
        ))

        var content: [NSView] = []
        content.append(CardView(title: "Как читать", content: [
            makeLabel("Сторонние элементы можно остановить и удалить. «Система macOS» — элементы Apple, они защищены и только показываются. Пометки вроде «похоже на майнер» — признаки, а не диагноз; это не антивирус.",
                      font: .systemFont(ofSize: 12), color: .secondaryLabelColor, lines: 3)
        ]))

        if let note {
            content.append(NoticeCard(text: note))
        }

        if loading && items.isEmpty {
            content.append(CardView(title: "Читаю автозапуск", content: [
                makeLabel("Секунду…", font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor)
            ]))
        }

        let third = items.filter { !$0.isSystem }
        let system = items.filter { $0.isSystem }
        let cron = showSystem ? "" : Autostart.cronText()
        if !cron.isEmpty {
            content.append(CardView(title: "Задачи cron", content: [
                makeLabel("Найдены задачи cron (правятся через crontab -e в Терминале):",
                          font: .systemFont(ofSize: 11), color: .secondaryLabelColor, lines: 2),
                makeLabel(cron, font: .systemFont(ofSize: 10.5), color: .secondaryLabelColor, lines: 6)
            ]))
        }

        if !loginItems.isEmpty {
            content.append(loginItemsCard())
        }

        content.append(CardView(title: "Найдено", content: [
            hstack([
                makeLabel("\(third.count)", font: .monospacedDigitSystemFont(ofSize: 26, weight: .semibold), color: .labelColor),
                makeLabel("сторонних", font: .systemFont(ofSize: 12), color: .secondaryLabelColor),
                spacer(),
                makeLabel("\(system.count)", font: .monospacedDigitSystemFont(ofSize: 26, weight: .semibold), color: .labelColor),
                makeLabel("система macOS", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
            ])
        ]))

        if showSystem {
            if system.isEmpty {
                content.append(CardView(title: "Система macOS", content: [
                    makeLabel("Системных элементов не найдено.", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
                ]))
            }
            for item in system.prefix(80) { content.append(card(item)) }
            if system.count > 80 {
                content.append(CardView(title: "Показаны не все", content: [
                    makeLabel("Ещё \(system.count - 80) системных элементов.", font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
                ]))
            }
        } else {
            if third.isEmpty {
                content.append(CardView(title: "Сторонние", content: [
                    makeLabel("Сторонних элементов автозапуска не найдено.", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
                ]))
            }
            for item in third { content.append(card(item)) }
        }

        scroll.setContent(content)
    }

    private func loginItemsCard() -> NSView {
        let open = PillButton(title: "Открыть «Объекты входа»", kind: .secondary,
                              target: self, action: #selector(openLoginSettings))
        var views: [NSView] = [
            makeLabel("Что зарегистрировано в системных «Объектах входа» (включая фоновые задачи). Отключаются и удаляются в настройках macOS.",
                      font: .systemFont(ofSize: 11), color: .secondaryLabelColor, lines: 2),
            hstack([open, spacer()])
        ]
        for item in loginItems {
            let name = makeLabel(item.name, font: .systemFont(ofSize: 12.5, weight: .medium), color: .labelColor)
            let state = makeLabel(item.enabled ? "включён" : "выключен",
                                  font: .systemFont(ofSize: 11, weight: .medium),
                                  color: item.enabled ? .systemGreen : .secondaryLabelColor)
            state.alignment = .right
            state.widthAnchor.constraint(equalToConstant: 80).isActive = true
            let meta = makeLabel("\(item.kindText) · \(item.isSystem ? "Система macOS" : "Сторонний") · \(item.bundleID)",
                                 font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor)
            meta.lineBreakMode = .byTruncatingMiddle
            views.append(vstack([hstack([name, spacer(), state]), meta], spacing: 1))
        }
        return CardView(title: "Объекты входа", content: views)
    }

    @objc private func openLoginSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func card(_ item: LaunchItem) -> NSView {
        let title = makeLabel(item.label, font: .systemFont(ofSize: 13, weight: .medium), color: .labelColor)
        let kind = makeLabel("\(item.kind.rawValue) · \(item.isSystem ? "Система macOS" : "Сторонний")",
                             font: .systemFont(ofSize: 11), color: .secondaryLabelColor)

        let trustColor: NSColor
        switch item.trust {
        case .apple: trustColor = .secondaryLabelColor
        case .signed: trustColor = .systemGreen
        case .unsigned: trustColor = .systemOrange
        }
        let trust = makeLabel("Подпись: " + item.trust.rawValue, font: .systemFont(ofSize: 11, weight: .medium), color: trustColor)

        let command = makeLabel(item.command.isEmpty ? item.program : item.command,
                                font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor, lines: 3)
        command.lineBreakMode = .byTruncatingMiddle
        let plist = makeLabel(item.plist, font: .systemFont(ofSize: 10), color: .tertiaryLabelColor)
        plist.lineBreakMode = .byTruncatingMiddle

        var views: [NSView] = [title, kind, trust, command, plist]
        if let payload = item.payload, payload != item.program {
            let p = makeLabel("Запускает: \(payload)", font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor)
            p.lineBreakMode = .byTruncatingMiddle
            views.append(p)
        }

        let warnings = Suspicious.warnings(path: item.payload ?? item.program, command: item.command)
        if !warnings.isEmpty {
            views.append(makeLabel("Признаки: " + warnings.joined(separator: ", "),
                                   font: .systemFont(ofSize: 11, weight: .medium), color: .systemOrange, lines: 2))
        }

        if !item.isSystem {
            let remove = PillButton(title: "Удалить полностью…", kind: .secondary, target: self, action: #selector(removeTapped(_:)))
            remove.tag = items.firstIndex(where: { $0.id == item.id }) ?? -1
            remove.isEnabled = !busy
            views.append(hstack([remove, spacer()]))
        }
        return CardView(title: item.isSystem ? "Система macOS" : "Сторонний элемент", content: views)
    }

    // MARK: действия

    @objc private func reload() {
        guard !loading else { return }
        loading = true
        render()
        DispatchQueue.global(qos: .userInitiated).async {
            let list = Autostart.scan()
            let logins = LoginItems.scan()
            DispatchQueue.main.async {
                self.items = list
                self.loginItems = logins
                self.loading = false
                self.render()
            }
        }
    }

    @objc private func toggleSystem() {
        showSystem.toggle()
        render()
    }

    @objc private func removeTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < items.count else { return }
        let item = items[sender.tag]
        guard !item.isSystem else { return }

        let alert = NSAlert()
        alert.messageText = "Удалить «\(item.label)»?"
        var text = "Автозапуск будет остановлен, элемент запуска удалён."
        if let payload = item.payload {
            if Autostart.outerApp(payload) != nil {
                text += "\nПриложение и его следы тоже будут удалены."
            } else {
                text += "\nФайл программы тоже будет удалён: \(payload)"
            }
        }
        text += "\n\nДля системных папок потребуется пароль администратора."
        alert.informativeText = text
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Отмена")
        alert.alertStyle = .critical
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        busy = true
        note = "Удаляю «\(item.label)»…"
        render()

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Autostart.remove(item, permanent: true) { _ in }

            DispatchQueue.main.async {
                self.busy = false
                var text = "«\(item.label)»: удалено \(objectsLabel(result.removed))."
                if !result.failures.isEmpty {
                    text += " Не удалось: \(result.failures.count) — нужен пароль администратора или файл занят."
                }
                if !result.note.isEmpty { text += " " + result.note }
                self.note = text
                self.reload()
            }
        }
    }
}
