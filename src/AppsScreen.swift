import AppKit

final class AppsScreen: ScreenView {
    private var query = ""
    private var icons: [String: NSImage] = [:]
    private var expanded: String?
    private var plan: UninstallPlan?
    private var planLoading = false
    private var leftovers: [Leftover] = []
    private var leftoversLoading = false
    private var includePersonal = true
    private var permanent = false
    private var busy = false
    private var status: String?
    private var adminPaths: [String] = []
    private var needsDiskAccess = false

    override func render() {
        let refresh = PillButton(title: "Обновить", kind: .secondary,
                                 target: self, action: #selector(reload))

        let search = NSSearchField()
        search.placeholderString = "Поиск приложения"
        search.stringValue = query
        search.target = self
        search.action = #selector(searchChanged(_:))
        search.translatesAutoresizingMaskIntoConstraints = false
        search.widthAnchor.constraint(equalToConstant: 240).isActive = true

        install(header: PageHeader(
            title: "Приложения",
            subtitle: "Всё, что установлено: приложения, их файлы и хвосты",
            trailing: [spacer(), search, refresh]
        ))

        var content: [NSView] = []

        if let status {
            content.append(NoticeCard(text: status))
        }
        if needsDiskAccess {
            let settings = PillButton(title: "Открыть настройки доступа", kind: .secondary,
                                      target: self, action: #selector(openAccessSettings))
            let retry = PillButton(title: "Повторить удаление", kind: .secondary,
                                   target: self, action: #selector(retryFailed))
            content.append(CardView(title: "Нужен полный доступ к диску", content: [
                makeLabel("Контейнеры удалённых приложений защищены системой. Разрешите «Крысе» полный доступ: Системные настройки → Конфиденциальность и безопасность → Полный доступ к диску → включить «Крысу». Затем нажмите «Повторить удаление».",
                          font: .systemFont(ofSize: 12), color: .secondaryLabelColor, lines: 4),
                hstack([settings, retry, spacer()])
            ]))
        } else if !adminPaths.isEmpty {
            let adminButton = PillButton(title: "Удалить с правами администратора", kind: .secondary,
                                         target: self, action: #selector(removeWithAdmin))
            content.append(CardView(title: "Осталось системное", content: [
                makeLabel("Эти пути лежат в системных папках. Чтобы убрать их, нужен пароль администратора.",
                          font: .systemFont(ofSize: 12), color: .secondaryLabelColor, lines: 2),
                hstack([adminButton, spacer()])
            ]))
        }

        if model.appsLoading && model.apps.isEmpty {
            content.append(CardView(title: "Собираю список", content: [
                makeLabel("Сканирую систему…", font: .systemFont(ofSize: 12.5),
                          color: .secondaryLabelColor)
            ]))
        }

        let filtered = filteredApps()
        if filtered.isEmpty && !model.apps.isEmpty {
            content.append(CardView(title: "Ничего не найдено", content: [
                makeLabel("Попробуйте другой запрос.", font: .systemFont(ofSize: 12.5),
                          color: .secondaryLabelColor)
            ]))
        }

        content.append(summaryCard(filtered))

        // Список бывает большим: рисуем первые 60, остальное — через поиск.
        let visible = Array(filtered.prefix(60))
        for app in visible {
            content.append(appCard(app))
        }
        if filtered.count > visible.count {
            content.append(CardView(title: "Показаны не все", content: [
                makeLabel("Найдено \(filtered.count) приложений, показаны первые 60. Уточните поиск, чтобы найти нужное.",
                          font: .systemFont(ofSize: 12), color: .secondaryLabelColor, lines: 2)
            ]))
        }

        scroll.setContent(content)
    }

    private func filteredApps() -> [AppEntry] {
        guard !query.isEmpty else { return model.apps }
        let needle = query.lowercased()
        return model.apps.filter {
            $0.name.lowercased().contains(needle) || $0.bundleID.lowercased().contains(needle)
        }
    }

    private func summaryCard(_ apps: [AppEntry]) -> NSView {
        let total = apps.reduce(Int64(0)) { $0 + $1.bytes }
        return CardView(title: "Найдено", content: [
            hstack([
                makeLabel("\(apps.count)", font: .monospacedDigitSystemFont(ofSize: 30, weight: .semibold),
                          color: .labelColor),
                makeLabel("приложений · \(Sizes.human(total))", font: .systemFont(ofSize: 12.5),
                          color: .secondaryLabelColor),
                spacer()
            ])
        ])
    }

    private func appCard(_ app: AppEntry) -> NSView {
        let isOpen = expanded == app.id

        let name = makeLabel(app.name, font: .systemFont(ofSize: 14, weight: .medium), color: .labelColor)
        let path = makeLabel(app.bundleID.isEmpty ? app.path : "\(app.bundleID) · \(app.path)",
                             font: .systemFont(ofSize: 11), color: .tertiaryLabelColor)
        path.lineBreakMode = .byTruncatingMiddle
        let size = makeLabel(app.bytes > 0 ? Sizes.human(app.bytes) : "—", font: Style.metric, color: .secondaryLabelColor)
        size.alignment = .right
        size.widthAnchor.constraint(equalToConstant: 86).isActive = true
        let chevron = makeLabel(isOpen ? "▾" : "▸", font: .systemFont(ofSize: 12), color: .tertiaryLabelColor)

        let row = ClickRow()
        row.onClick = { [weak self] in self?.toggle(app) }
        let icon = iconView(for: app)
        let inner = hstack([icon, vstack([name, path], spacing: 1), spacer(), size, chevron], spacing: 10)
        row.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: row.topAnchor, constant: 3),
            inner.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            inner.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -3)
        ])

        var items: [NSView] = [row]
        if isOpen {
            items.append(contentsOf: detail(for: app))
        }
        return CardView(title: "Приложение", content: items)
    }

    // MARK: содержимое раскрытой карточки

    private func detail(for app: AppEntry) -> [NSView] {
        if planLoading || leftoversLoading {
            return [makeLabel("Ищу следы и готовлю план удаления…", font: .systemFont(ofSize: 12),
                              color: .secondaryLabelColor)]
        }
        guard let plan else {
            return [makeLabel("Не удалось получить план удаления.", font: .systemFont(ofSize: 12),
                              color: .secondaryLabelColor)]
        }

        var views: [NSView] = []

        views.append(MetricRow(label: "Файлы приложения",
                               value: "\(plan.files.count) · \(Sizes.human(plan.files.reduce(0) { $0 + $1.bytes }))"))
        if !plan.data.isEmpty {
            views.append(MetricRow(label: "Данные приложения",
                                   value: "\(plan.data.count) · \(Sizes.human(plan.data.reduce(0) { $0 + $1.bytes }))"))
        }
        if !plan.kept.isEmpty {
            views.append(MetricRow(label: "Личные данные",
                                   value: "\(plan.kept.count) · \(Sizes.human(plan.kept.reduce(0) { $0 + $1.bytes }))"))
        }

        for item in (plan.files + plan.data).prefix(6) {
            views.append(pathRow(item))
        }
        if plan.files.count + plan.data.count > 6 {
            views.append(makeLabel("и ещё \(plan.files.count + plan.data.count - 6)…",
                                   font: .systemFont(ofSize: 11), color: .tertiaryLabelColor))
        }

        let userLeftovers = leftovers.filter { !$0.isSystem }
        let systemLeftovers = leftovers.filter { $0.isSystem }

        if !userLeftovers.isEmpty {
            views.append(makeLabel("Следы в системе — то, что остаётся после обычного удаления:",
                                   font: .systemFont(ofSize: 11), color: .secondaryLabelColor, lines: 2))
            let grouped = Dictionary(grouping: userLeftovers, by: \.category)
            let ordered = grouped.sorted { lhs, rhs in
                lhs.value.reduce(Int64(0)) { $0 + $1.bytes } > rhs.value.reduce(Int64(0)) { $0 + $1.bytes }
            }
            for (category, items) in ordered {
                let bytes = items.reduce(Int64(0)) { $0 + $1.bytes }
                views.append(MetricRow(label: category, value: "\(items.count) · \(Sizes.human(bytes))"))
            }
            for item in userLeftovers.prefix(8) {
                views.append(leftoverRow(item))
            }
            if userLeftovers.count > 8 {
                views.append(makeLabel("и ещё \(userLeftovers.count - 8)…",
                                       font: .systemFont(ofSize: 11), color: .tertiaryLabelColor))
            }
        }

        if !systemLeftovers.isEmpty {
            views.append(makeLabel("В системных папках найдено \(objectsLabel(systemLeftovers.count)) — для них нужен пароль администратора, они пропускаются.",
                                   font: .systemFont(ofSize: 11), color: .tertiaryLabelColor, lines: 2))
        }

        let personal = checkbox("Удалить и личные данные", on: includePersonal,
                                action: #selector(togglePersonal))
        let wipe = checkbox("Безвозвратно (мимо Корзины)", on: permanent,
                            action: #selector(togglePermanent))

        let remove = PillButton(title: busy ? "Удаляю…" : "Удалить", kind: .primary,
                                target: self, action: #selector(removeTapped))
        remove.isEnabled = !busy

        views.append(hstack([personal, wipe]))
        views.append(hstack([remove, spacer()]))
        return views
    }

    private func leftoverRow(_ item: Leftover) -> NSView {
        let label = makeLabel(item.path, font: .systemFont(ofSize: 10.5), color: .secondaryLabelColor)
        label.lineBreakMode = .byTruncatingMiddle
        let size = makeLabel(Sizes.human(item.bytes), font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor)
        size.alignment = .right
        size.widthAnchor.constraint(equalToConstant: 70).isActive = true
        return hstack([label, spacer(), size])
    }

    private func iconView(for app: AppEntry) -> NSView {
        let image: NSImage
        if let cached = icons[app.id] {
            image = cached
        } else {
            image = NSWorkspace.shared.icon(forFile: app.path)
            icons[app.id] = image
        }
        let view = NSImageView()
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 34).isActive = true
        view.heightAnchor.constraint(equalToConstant: 34).isActive = true
        return view
    }

    private func pathRow(_ item: UninstallPlan.Item) -> NSView {
        let label = makeLabel(item.raw, font: .systemFont(ofSize: 10.5), color: .secondaryLabelColor)
        label.lineBreakMode = .byTruncatingMiddle
        let size = makeLabel(Sizes.human(item.bytes), font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor)
        size.alignment = .right
        size.widthAnchor.constraint(equalToConstant: 70).isActive = true
        return hstack([label, spacer(), size])
    }

    private func checkbox(_ title: String, on: Bool, action: Selector) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: self, action: action)
        button.state = on ? .on : .off
        button.font = .systemFont(ofSize: 12)
        return button
    }

    // MARK: действия

    @objc private func openAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func retryFailed() {
        let paths = adminPaths
        guard !paths.isEmpty else { return }
        busy = true
        render()
        DispatchQueue.global(qos: .userInitiated).async {
            var result = Apps.removePaths(paths.map { ($0, Int64(0)) }, permanent: true)
            var remaining = result.failures
            if !remaining.isEmpty {
                let admin = Apps.removeWithAdmin(remaining)
                remaining = admin.failures
            }
            DispatchQueue.main.async {
                self.busy = false
                self.adminPaths = remaining
                self.needsDiskAccess = remaining.contains { $0.contains("/Library/Containers/") }
                self.status = remaining.isEmpty
                    ? "Остатки удалены: \(objectsLabel(result.removed))."
                    : "Пока осталось \(objectsLabel(remaining.count)) — проверьте, включён ли полный доступ."
                self.render()
                self.model.loadApps()
            }
        }
    }

    @objc private func removeWithAdmin() {
        let paths = adminPaths
        let alert = NSAlert()
        alert.messageText = "Удалить с правами администратора?"
        alert.informativeText = "Будет удалено \(objectsLabel(paths.count)) из системных папок. Потребуется пароль."
        alert.addButton(withTitle: "Продолжить")
        alert.addButton(withTitle: "Отмена")
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Apps.removeWithAdmin(paths)
            DispatchQueue.main.async {
                self.adminPaths = result.failures
                self.status = "С правами администратора удалено \(objectsLabel(result.removed))."
                if !result.failures.isEmpty { self.status? += " Осталось: \(result.failures.count)." }
                self.render()
                self.model.loadApps()
            }
        }
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        query = sender.stringValue
        render()
    }

    @objc private func reload() {
        expanded = nil
        plan = nil
        status = nil
        model.loadApps()
    }

    private func toggle(_ app: AppEntry) {
        if expanded == app.id {
            expanded = nil
            plan = nil
            render()
            return
        }
        expanded = app.id
        plan = nil
        planLoading = true
        leftoversLoading = true
        leftovers = []
        includePersonal = true
        permanent = true
        render()

        DispatchQueue.global(qos: .userInitiated).async {
            let built = Apps.plan(for: app)
            let traces = Leftovers.scan(bundleID: app.bundleID, name: app.name)
            let size = app.bytes > 0 ? app.bytes : Leftovers.sizeOf(app.path)
            DispatchQueue.main.async {
                if size > 0, let index = self.model.apps.firstIndex(where: { $0.id == app.id }) {
                    let entry = self.model.apps[index]
                    self.model.apps[index] = AppEntry(id: entry.id, name: entry.name,
                                                      bundleID: entry.bundleID, path: entry.path,
                                                      source: entry.source,
                                                      uninstallName: entry.uninstallName, bytes: size)
                }
                self.plan = built
                self.leftovers = traces
                self.planLoading = false
                self.leftoversLoading = false
                self.render()
            }
        }
    }

    @objc private func togglePersonal(_ sender: NSButton) {
        includePersonal = sender.state == .on
    }

    @objc private func togglePermanent(_ sender: NSButton) {
        permanent = sender.state == .on
    }

    @objc private func removeTapped() {
        guard let app = model.apps.first(where: { $0.id == expanded }), let plan else { return }

        var targets: [(path: String, bytes: Int64)] = []

        if plan.files.isEmpty {
            targets.append((app.path, app.bytes))
        } else {
            for item in plan.files where !item.isSystem { targets.append((item.path, item.bytes)) }
        }
        for item in plan.data where !item.isSystem { targets.append((item.path, item.bytes)) }
        if includePersonal {
            for item in plan.kept where !item.isSystem { targets.append((item.path, item.bytes)) }
        }
        for item in leftovers where !item.isSystem {
            targets.append((item.path, item.bytes))
        }
        if includePersonal {
            for item in leftovers where item.isSystem {
                targets.append((item.path, item.bytes))
            }
        }

        var unique = Set<String>()
        targets = targets.filter { unique.insert($0.path).inserted }
        let totalBytes = targets.reduce(Int64(0)) { $0 + $1.bytes }

        let alert = NSAlert()
        alert.messageText = "Удалить «\(app.name)»?"
        let mode = permanent ? "Безвозвратно" : "В Корзину"
        alert.informativeText = """
        \(mode): приложение и \(objectsLabel(targets.count)).
        Освободится \(Sizes.human(totalBytes)).
        \(permanent ? "Отменить это будет нельзя." : "Файлы можно будет вернуть из Корзины.")
        """
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Отмена")
        alert.alertStyle = .critical

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        busy = true
        status = nil
        render()

        let snapshot = targets
        let personal = includePersonal
        let wipe = permanent

        DispatchQueue.global(qos: .userInitiated).async {
            // То, что нельзя стереть своими правами (например, приложения из App Store),
            // сразу уходит на удаление с правами администратора.
            let userTargets = snapshot.filter { !Apps.requiresAdmin($0.path) }
            let adminTargets = snapshot.filter { Apps.requiresAdmin($0.path) }

            var result = Apps.removePaths(userTargets, permanent: wipe)
            var adminNote = ""

            if !adminTargets.isEmpty {
                let adminResult = Apps.removeWithAdmin(adminTargets.map { $0.path })
                result.removed += adminResult.removed
                result.freed += adminTargets.prefix(adminResult.removed).reduce(Int64(0)) { $0 + $1.bytes }
                result.failures = result.failures + adminResult.failures
                if adminResult.removed == 0 && !adminResult.failures.isEmpty {
                    adminNote = " Отмена ввода пароля администратора."
                }
            }

            DispatchQueue.main.async {
                self.busy = false
                self.expanded = nil
                self.plan = nil
                self.leftovers = []
                var text = "«\(app.name)»: удалено \(objectsLabel(result.removed)), освобождено \(Sizes.human(result.freed))."
                if !result.failures.isEmpty {
                    text += " Не удалось: \(result.failures.count) — файл занят или защищён системой."
                }
                text += adminNote
                if !personal {
                    text += " Личные данные оставлены."
                }
                self.status = text
                self.adminPaths = result.failures
                self.needsDiskAccess = result.failures.contains { $0.contains("/Library/Containers/") }
                self.render()
                self.model.loadApps()
            }
        }
    }

}
