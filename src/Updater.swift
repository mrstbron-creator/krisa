import Foundation
import AppKit

// MARK: - Данные об обновлении

struct UpdateInfo {
    let version: String        // без префикса v, например «1.1.0»
    let tag: String            // как в GitHub, например «v1.1.0»
    let notes: String          // описание релиза
    let pageURL: URL?
    let assetURL: URL?         // zip с приложением, если приложен к релизу
    let publishedAt: Date?
}

extension Notification.Name {
    /// Пришло уведомление: доступна новая версия (объект — UpdateInfo).
    static let krisaUpdateAvailable = Notification.Name("KrisaUpdateAvailable")
}

// MARK: - Проверка и установка обновлений

enum Updater {

    static let repository = "mrstbron-creator/krisa"

    /// Версия запущенного приложения. Переменная окружения нужна только для проверки.
    static var currentVersion: String {
        if let override = ProcessInfo.processInfo.environment["KRISA_VERSION_OVERRIDE"], !override.isEmpty {
            return override
        }
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
    }

    /// Сравнение версий по числам: 1.10.0 новее 1.9.1.
    static func isNewer(_ remote: String, than local: String) -> Bool {
        let remoteParts = remote.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            .split(separator: ".").map { Int($0) ?? 0 }
        let localParts = local.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            .split(separator: ".").map { Int($0) ?? 0 }
        let count = max(remoteParts.count, localParts.count)
        for index in 0..<count {
            let a = index < remoteParts.count ? remoteParts[index] : 0
            let b = index < localParts.count ? localParts[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    // MARK: проверка

    /// Запрашивает последний релиз на GitHub. В completion — nil, если обновлений нет.
    static func check(completion: @escaping (Result<UpdateInfo?, Error>) -> Void) {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            completion(.success(nil)); return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Krisa/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                completion(.failure(error)); return
            }
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(.failure(UpdateError("GitHub вернул непонятный ответ."))); return
            }
            if let message = json["message"] as? String, json["tag_name"] == nil {
                // 404 — релизов ещё нет; 403 — лимит запросов.
                if message.lowercased().contains("rate limit") {
                    completion(.failure(UpdateError("Слишком много запросов к GitHub. Попробуйте позже.")))
                } else {
                    completion(.success(nil))
                }
                return
            }

            let tag = json["tag_name"] as? String ?? ""
            guard !tag.isEmpty else { completion(.success(nil)); return }

            let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            let page = (json["html_url"] as? String).flatMap(URL.init(string:))
            let assets = json["assets"] as? [[String: Any]] ?? []
            let zip = assets.first { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".zip") }
            let assetURL = (zip?["browser_download_url"] as? String).flatMap(URL.init(string:))

            var published: Date?
            if let raw = json["published_at"] as? String {
                let formatter = ISO8601DateFormatter()
                published = formatter.date(from: raw)
            }

            let info = UpdateInfo(version: version, tag: tag,
                                  notes: (json["body"] as? String) ?? "",
                                  pageURL: page, assetURL: assetURL, publishedAt: published)
            let result: UpdateInfo? = isNewer(version, than: currentVersion) ? info : nil
            completion(.success(result))
        }.resume()
    }

    // MARK: установка

    struct UpdateError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// Скачивает релизный zip и распаковывает приложение во временную папку.
    static func download(_ info: UpdateInfo, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let assetURL = info.assetURL else {
            completion(.failure(UpdateError("К релизу не приложен архив с приложением."))); return
        }
        let bundleURL = Bundle.main.bundleURL
        let parent = bundleURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            completion(.failure(UpdateError("Папка с приложением защищена от записи. Скачайте новую версию со страницы релиза.")))
            return
        }

        var request = URLRequest(url: assetURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 120)
        request.setValue("Krisa/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, _, error in
            if let error {
                completion(.failure(UpdateError("Не удалось скачать обновление: \(error.localizedDescription)"))); return
            }
            guard let data, !data.isEmpty else {
                completion(.failure(UpdateError("Архив обновления пуст."))); return
            }

            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("krisa-update-\(UUID().uuidString)")
            let zipURL = workDir.appendingPathComponent("update.zip")
            do {
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                try data.write(to: zipURL)
            } catch {
                completion(.failure(UpdateError("Не удалось сохранить архив: \(error.localizedDescription)"))); return
            }

            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-x", "-k", zipURL.path, workDir.path]
            ditto.standardOutput = FileHandle.nullDevice
            ditto.standardError = FileHandle.nullDevice
            do { try ditto.run() } catch {
                completion(.failure(UpdateError("Не удалось распаковать архив."))); return
            }
            ditto.waitUntilExit()
            guard ditto.terminationStatus == 0 else {
                completion(.failure(UpdateError("Архив повреждён."))); return
            }

            guard let items = try? FileManager.default.contentsOfDirectory(at: workDir, includingPropertiesForKeys: nil),
                  let newApp = items.first(where: { $0.pathExtension == "app" }) else {
                completion(.failure(UpdateError("В архиве нет приложения."))); return
            }

            let plistURL = newApp.appendingPathComponent("Contents/Info.plist")
            guard let plistData = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
                  let newVersion = plist["CFBundleShortVersionString"] as? String,
                  newVersion == info.version else {
                completion(.failure(UpdateError("Версия в архиве не совпадает с релизом."))); return
            }

            completion(.success(newApp))
        }.resume()
    }

    /// Запускает отдельный скрипт: он ждёт закрытия приложения, подменяет бандл и открывает новый.
    static func installAndRestart(newApp: URL) throws {
        let current = Bundle.main.bundleURL
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("krisa-install-\(UUID().uuidString).sh")

        let script = """
        #!/bin/bash
        APP=\(shellQuote(current.path))
        NEW=\(shellQuote(newApp.path))
        PID=\(ProcessInfo.processInfo.processIdentifier)
        for i in $(seq 1 150); do
          if ! kill -0 "$PID" 2>/dev/null; then break; fi
          sleep 0.2
        done
        sleep 0.5
        BACKUP="${APP}.update-backup"
        /bin/rm -rf "$BACKUP" 2>/dev/null
        if /bin/mv "$APP" "$BACKUP"; then
          if /bin/mv "$NEW" "$APP"; then
            /usr/bin/xattr -dr com.apple.quarantine "$APP" 2>/dev/null
            /bin/rm -rf "$BACKUP" 2>/dev/null
            /usr/bin/open "$APP"
            exit 0
          else
            /bin/mv "$BACKUP" "$APP"
          fi
        fi
        exit 1
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", "nohup /bin/bash \(shellQuote(scriptURL.path)) >/dev/null 2>&1 &"]
        try process.run()
        process.waitUntilExit()
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
