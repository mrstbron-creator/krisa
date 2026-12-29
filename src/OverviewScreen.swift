import AppKit

// MARK: - База экрана

class ScreenView: NSView {
    let model: AppModel
    let scroll = ScrollStack()
    private var headerView: NSView?

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func install(header: NSView) {
        headerView?.removeFromSuperview()
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor)
        ])
        headerView = header
    }

    func render() {}
}

// MARK: - Обзор

final class OverviewScreen: ScreenView {
    private var refreshButton: PillButton?

    override func render() {
        let status = model.status
        let subtitle: String
        if let status {
            var parts: [String] = []
            if let host = status.host { parts.append(host) }
            if let up = status.uptime { parts.append("работает \(up)") }
            if let last = model.lastUpdate {
                let formatter = DateFormatter()
                formatter.dateFormat = "HH:mm:ss"
                parts.append("обновлено в \(formatter.string(from: last))")
            }
            subtitle = parts.joined(separator: " · ")
        } else {
            subtitle = model.statusLoading ? "Собираю данные…" : "Данные ещё не получены"
        }

        let button = PillButton(title: "Обновить", kind: .secondary,
                                target: self, action: #selector(refresh))
        refreshButton = button
        install(header: PageHeader(title: "Обзор", subtitle: subtitle, trailing: [spacer(), button]))

        var content: [NSView] = []
        if let error = model.statusError, status == nil {
            content.append(ErrorCard(text: error))
        }

        content.append(row(healthCard(status), cpuCard(status)))
        content.append(row(memoryCard(status), diskCard(status)))
        content.append(row(networkCard(status), thermalCard(status)))

        if let processes = status?.top_processes, !processes.isEmpty {
            content.append(processesCard(processes))
        }

        scroll.setContent(content)
    }

    @objc private func refresh() { model.loadStatus() }

    private func row(_ a: NSView, _ b: NSView) -> NSView {
        let stack = NSStackView(views: [a, b])
        stack.orientation = .horizontal
        stack.distribution = .fillEqually
        stack.alignment = .top
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func verdict(_ score: Int) -> String {
        switch score {
        case 90...: return "Отлично"
        case 75..<90: return "Хорошо"
        case 50..<75: return "Есть замечания"
        default: return "Требует внимания"
        }
    }

    private func pressure(_ raw: String?) -> String {
        switch (raw ?? "").lowercased() {
        case "normal": return "В норме"
        case "warn", "warning", "elevated": return "Повышенное"
        case "critical": return "Критичное"
        default: return ""
        }
    }

    private func healthCard(_ status: StatusSnapshot?) -> NSView {
        let score = status?.health_score ?? 0
        let big = makeLabel("\(score)", font: Style.big, color: .labelColor)
        let of = makeLabel("/ 100", font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
        let verdictLabel = makeLabel(verdict(score), font: .systemFont(ofSize: 12.5, weight: .medium),
                                     color: .secondaryLabelColor)
        let bar = BarView(height: 8)
        bar.value = Double(score) / 100

        return CardView(title: "Состояние", content: [
            hstack([big, of, spacer(), verdictLabel]),
            bar,
            MetricRow(label: "Процессов запущено", value: "\(status?.procs ?? 0)"),
            MetricRow(label: "Корзина", value: Sizes.human(status?.trash_size ?? 0))
        ])
    }

    private func cpuCard(_ status: StatusSnapshot?) -> NSView {
        let usage = status?.cpu?.usage ?? 0
        let big = makeLabel(String(format: "%.0f", usage), font: Style.big, color: .labelColor)
        let percent = makeLabel("%", font: .systemFont(ofSize: 18), color: .secondaryLabelColor)
        let load = makeLabel(String(format: "нагрузка %.2f", status?.cpu?.load1 ?? 0),
                             font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                             color: .secondaryLabelColor)
        let bar = BarView(height: 8)
        bar.value = usage / 100

        var items: [NSView] = [
            hstack([big, percent, spacer(), load]),
            bar,
            MetricRow(label: "Потоков", value: "\(status?.cpu?.logical_cpu ?? 0)")
        ]
        if let cores = status?.cpu?.per_core, !cores.isEmpty {
            let bars = CoreBarsView(values: cores)
            bars.heightAnchor.constraint(equalToConstant: 26).isActive = true
            items.append(bars)
        }
        return CardView(title: "Процессор", content: items)
    }

    private func memoryCard(_ status: StatusSnapshot?) -> NSView {
        let used = Double(status?.memory?.used ?? 0)
        let total = max(Double(status?.memory?.total ?? 1), 1)
        let big = makeLabel(Sizes.human(Int64(used)), font: .monospacedDigitSystemFont(ofSize: 28, weight: .semibold),
                            color: .labelColor)
        let of = makeLabel("из \(Sizes.human(Int64(total)))", font: .systemFont(ofSize: 13),
                           color: .secondaryLabelColor)
        let bar = BarView(height: 8)
        bar.value = used / total

        var items: [NSView] = [hstack([big, of, spacer()]), bar]
        if let available = status?.memory?.available {
            items.append(MetricRow(label: "Доступно", value: Sizes.human(available)))
        }
        let pressureText = pressure(status?.memory?.pressure)
        if !pressureText.isEmpty {
            items.append(MetricRow(label: "Давление памяти", value: pressureText))
        }
        if let swap = status?.memory?.swap_used, swap > 0 {
            items.append(MetricRow(label: "Файл подкачки", value: Sizes.human(swap)))
        }
        return CardView(title: "Память", content: items)
    }

    private func diskCard(_ status: StatusSnapshot?) -> NSView {
        let disk = status?.disks?.first(where: { $0.external != true }) ?? status?.disks?.first
        let used = Double(disk?.used ?? 0)
        let total = max(Double(disk?.total ?? 1), 1)
        let big = makeLabel(Sizes.human(Int64(used)), font: .monospacedDigitSystemFont(ofSize: 28, weight: .semibold),
                            color: .labelColor)
        let of = makeLabel("из \(Sizes.human(Int64(total)))", font: .systemFont(ofSize: 13),
                           color: .secondaryLabelColor)
        let free = makeLabel("свободно \(Sizes.human(Int64(max(total - used, 0))))",
                             font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        let bar = BarView(height: 8)
        bar.value = used / total

        var items: [NSView] = [hstack([big, of, spacer(), free]), bar]
        if let read = status?.disk_io?.read_rate, let write = status?.disk_io?.write_rate {
            items.append(MetricRow(label: "Чтение", value: rate(read)))
            items.append(MetricRow(label: "Запись", value: rate(write)))
        }
        return CardView(title: "Диск", content: items)
    }

    private func networkCard(_ status: StatusSnapshot?) -> NSView {
        var items: [NSView] = []
        if let nets = status?.network?.sorted(by: { ($0.rx_rate_mbs ?? 0) > ($1.rx_rate_mbs ?? 0) }),
           let primary = nets.first {
            items.append(MetricRow(label: "Приём", value: rate(primary.rx_rate_mbs ?? 0)))
            items.append(MetricRow(label: "Передача", value: rate(primary.tx_rate_mbs ?? 0)))
            if let ip = primary.ip, !ip.isEmpty {
                items.append(MetricRow(label: "Адрес", value: ip))
            }
        } else {
            items.append(makeLabel("Обмена данными нет", font: .systemFont(ofSize: 12.5),
                                   color: .secondaryLabelColor))
        }
        return CardView(title: "Сеть", content: items)
    }

    private func thermalCard(_ status: StatusSnapshot?) -> NSView {
        var items: [NSView] = []
        if let temp = status?.thermal?.cpu_temp, temp > 0 {
            items.append(MetricRow(label: "Процессор", value: String(format: "%.0f °C", temp)))
        }
        if let gpu = status?.thermal?.gpu_temp, gpu > 0 {
            items.append(MetricRow(label: "Графика", value: String(format: "%.0f °C", gpu)))
        }
        if let fan = status?.thermal?.fan_speed, fan > 0 {
            items.append(MetricRow(label: "Вентиляторы", value: String(format: "%.0f об/мин", fan)))
        }
        if items.isEmpty {
            items.append(makeLabel("Датчики недоступны", font: .systemFont(ofSize: 12.5),
                                   color: .secondaryLabelColor))
        }
        return CardView(title: "Температура", content: items)
    }

    private func processesCard(_ processes: [StatusSnapshot.Proc]) -> NSView {
        var items: [NSView] = []
        for proc in processes.prefix(6) {
            let name = makeLabel(proc.name ?? "—", font: .systemFont(ofSize: 12.5), color: .labelColor)
            let cpu = makeLabel(String(format: "%.1f %%", proc.cpu ?? 0), font: Style.metric,
                                color: .secondaryLabelColor)
            cpu.alignment = .right
            cpu.widthAnchor.constraint(equalToConstant: 70).isActive = true

            // Красная кнопка «УБИТЬ!!!» слева от процента.
            let kill = PillButton(title: "УБИТЬ!!!", kind: .secondary, target: self, action: #selector(killProcess(_:)))
            kill.tag = proc.pid ?? 0

            items.append(hstack([name, spacer(), kill, cpu], spacing: 10))
        }
        return CardView(title: "Нагружают сильнее всего", content: items)
    }

    // MARK: - Завершение процесса

    @objc private func killProcess(_ sender: NSButton) {
        let pid = Int32(sender.tag)
        guard let info = model.processSnapshot.first(where: { $0.pid == pid }) else {
            model.loadStatus()
            return
        }

        if info.isUnkillable {
            let alert = NSAlert()
            alert.messageText = "«\(info.name)» завершить нельзя"
            alert.informativeText = "Это часть ядра macOS или launchd. Его не может завершить даже администратор — без него система перестанет работать."
            alert.addButton(withTitle: "Понятно")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }

        let alert = NSAlert()
        if info.canKill {
            alert.messageText = "УБИТЬ «\(info.name)»?"
            alert.informativeText = "Процесс и его дочерние процессы будут завершены принудительно (SIGKILL). Несохранённые данные могут пропасть."
            alert.addButton(withTitle: "УБИТЬ!!!")
            alert.addButton(withTitle: "Отмена")
            alert.alertStyle = .critical
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let error = Processes.terminate(info, signal: SIGKILL)
                DispatchQueue.main.async {
                    if let error { self.showKillResult(error) }
                    self.model.loadStatus()
                }
            }
        } else {
            alert.messageText = "УБИТЬ «\(info.name)» с правами администратора?"
            alert.informativeText = "Это системный процесс. Потребуется пароль администратора. Внимание: завершение системных процессов может закрыть текущий сеанс или привести к перезагрузке Mac. Несохранённые данные могут пропасть."
            alert.addButton(withTitle: "УБИТЬ!!!")
            alert.addButton(withTitle: "Отмена")
            alert.alertStyle = .critical
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let error = Processes.terminateWithAdmin(info)
                DispatchQueue.main.async {
                    if let error { self.showKillResult(error) }
                    self.model.loadStatus()
                }
            }
        }
    }

    private func showKillResult(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Не получилось"
        alert.informativeText = text
        alert.addButton(withTitle: "Хорошо")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func rate(_ value: Double) -> String {
        value >= 1000 ? String(format: "%.1f ГБ/с", value / 1000) : String(format: "%.1f МБ/с", value)
    }
}

// MARK: - Полоски по ядрам

final class CoreBarsView: NSView {
    private let values: [Double]
    init(values: [Double]) {
        self.values = Array(values.prefix(16))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard !values.isEmpty else { return }
        let gap: CGFloat = 4
        let width = max(2, (bounds.width - gap * CGFloat(values.count - 1)) / CGFloat(values.count))
        for (index, value) in values.enumerated() {
            let height = max(3, bounds.height * CGFloat(min(max(value, 0), 100)) / 100)
            let rect = NSRect(x: CGFloat(index) * (width + gap),
                              y: 0,
                              width: width,
                              height: height)
            NSColor.labelColor.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        }
    }
}

// MARK: - Ошибка

final class ErrorCard: NSView {
    init(text: String) {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .aqua)
        let icon = makeLabel("⚠", font: .systemFont(ofSize: 14), color: .systemRed)
        let label = makeLabel(text, font: .systemFont(ofSize: 12.5), color: .labelColor, lines: 0)
        let row = hstack([icon, label])
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 3
        layer?.backgroundColor = Palette.paperPink.cgColor
        layer?.borderWidth = 2
        layer?.borderColor = Palette.rust.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
}
