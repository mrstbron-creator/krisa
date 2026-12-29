import AppKit

final class DisksScreen: ScreenView {

    override func render() {
        let refresh = PillButton(title: "Обновить", kind: .secondary,
                                 target: self, action: #selector(reload))
        install(header: PageHeader(
            title: "Диски",
            subtitle: "Подключённые накопители и очистка",
            trailing: [spacer(), refresh]
        ))

        var content: [NSView] = []

        if let error = model.volumesError {
            content.append(ErrorCard(text: error))
        }
        if let message = model.diskMessage {
            content.append(NoticeCard(text: message))
        }

        if model.volumesLoading && model.volumes.isEmpty {
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            spinner.translatesAutoresizingMaskIntoConstraints = false
            spinner.widthAnchor.constraint(equalToConstant: 16).isActive = true
            spinner.heightAnchor.constraint(equalToConstant: 16).isActive = true
            content.append(CardView(title: "Ищу накопители", content: [
                hstack([spinner,
                        makeLabel("Опрошу систему…", font: .systemFont(ofSize: 12.5),
                                  color: .secondaryLabelColor),
                        spacer()])
            ]))
        }

        for volume in model.volumes {
            content.append(volumeCard(volume))
        }

        if model.volumes.isEmpty && !model.volumesLoading {
            content.append(CardView(title: "Накопителей не найдено", content: [
                makeLabel("Подключите флешку или диск — он появится здесь автоматически.",
                          font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor, lines: 2)
            ]))
        }

        scroll.setContent(content)
    }

    @objc private func reload() { model.loadVolumes() }

    // MARK: карточка тома

    private func volumeCard(_ volume: Volume) -> NSView {
        let busy = model.diskBusyID == volume.id

        let title = makeLabel(volume.name, font: .systemFont(ofSize: 16, weight: .semibold), color: .labelColor)
        let path = makeLabel(volume.mountPath, font: .systemFont(ofSize: 11), color: .tertiaryLabelColor)

        var badges: [NSView] = []
        if volume.isInternal { badges.append(badge("внутренний")) }
        if volume.isRemovable { badges.append(badge("съёмный")) }
        if volume.isEjectable { badges.append(badge("извлекаемый")) }
        if volume.isReadOnly { badges.append(badge("только чтение")) }

        let icon = NSImageView()
        icon.image = NSWorkspace.shared.icon(forFile: volume.mountPath)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 34).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 34).isActive = true

        let head = hstack([icon, vstack([title, path], spacing: 1), spacer()] + badges, spacing: 10)

        let free = makeLabel(Sizes.human(volume.free),
                             font: .monospacedDigitSystemFont(ofSize: 30, weight: .semibold), color: .labelColor)
        let of = makeLabel("свободно из \(Sizes.human(volume.total))",
                           font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor)
        let percent = makeLabel("занято \(Int(volume.usedFraction * 100)) %",
                                font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor)
        let row = hstack([free, of, spacer(), percent])

        let bar = BarView(height: 8)
        bar.value = volume.usedFraction

        var details: [NSView] = [
            MetricRow(label: "Файловая система", value: volume.fileSystem),
            MetricRow(label: "Устройство", value: volume.device),
            MetricRow(label: "Подключение", value: volume.bus)
        ]
        if volume.trashBytes > 0 {
            details.append(MetricRow(label: "Корзина тома", value: Sizes.human(volume.trashBytes)))
        }

        var actions: [NSView] = []
        if busy {
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            spinner.translatesAutoresizingMaskIntoConstraints = false
            spinner.widthAnchor.constraint(equalToConstant: 16).isActive = true
            spinner.heightAnchor.constraint(equalToConstant: 16).isActive = true
            actions.append(hstack([spinner,
                                   makeLabel(model.diskBusyText, font: .systemFont(ofSize: 12.5),
                                             color: .secondaryLabelColor),
                                   spacer()]))
        } else {
            let clean = PillButton(title: "Очистить", kind: .secondary,
                                   target: self, action: #selector(cleanTapped(_:)))
            clean.tag = index(of: volume)
            clean.isEnabled = volume.canClean

            var hint = ""
            if volume.isInternal {
                hint = "Внутренний диск не очищается: системные кэши требуют пароля администратора."
            } else if volume.isReadOnly {
                hint = "Том доступен только для чтения."
            }
            if !hint.isEmpty {
                actions.append(hstack([clean,
                                       makeLabel(hint, font: .systemFont(ofSize: 11),
                                                 color: .tertiaryLabelColor, lines: 2),
                                       spacer()]))
            } else {
                actions.append(hstack([clean, spacer()]))
            }
        }

        return CardView(title: "Накопитель", content: [head, row, bar] + details + actions)
    }

    private func badge(_ text: String) -> NSView {
        let label = makeLabel(text, font: .systemFont(ofSize: 10, weight: .medium), color: .secondaryLabelColor)
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 5
        box.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
        box.addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6)
        ])
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    private func index(of volume: Volume) -> Int {
        model.volumes.firstIndex(where: { $0.id == volume.id }) ?? -1
    }

    private func volume(at tag: Int) -> Volume? {
        guard tag >= 0, tag < model.volumes.count else { return nil }
        return model.volumes[tag]
    }

    // MARK: очистка

    @objc private func cleanTapped(_ sender: NSButton) {
        guard let volume = volume(at: sender.tag) else { return }

        let alert = NSAlert()
        alert.messageText = "Очистить «\(volume.name)»?"
        var text = "Будет удалено: служебные файлы тома и содержимое Корзины этого тома"
        if volume.trashBytes > 0 { text += " — \(Sizes.human(volume.trashBytes))" }
        text += ". Эти данные исчезнут безвозвратно. Форматирование не выполняется."
        alert.informativeText = text
        alert.addButton(withTitle: "Очистить")
        alert.addButton(withTitle: "Отмена")
        alert.alertStyle = .warning

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            model.cleanVolume(volume)
        }
    }
}

// MARK: - Сообщение

final class NoticeCard: NSView {
    init(text: String) {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .aqua)
        let icon = makeLabel("✓", font: .systemFont(ofSize: 13, weight: .semibold), color: .secondaryLabelColor)
        let label = makeLabel(text, font: .systemFont(ofSize: 12.5), color: .labelColor, lines: 3)
        let row = hstack([icon, label])
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11)
        ])
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 3
        layer?.backgroundColor = Palette.paper.cgColor
        layer?.borderWidth = 2
        layer?.borderColor = Palette.ink.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
}
