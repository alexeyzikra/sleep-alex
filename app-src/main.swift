import AppKit
import Foundation
import Darwin

private let serverPort = 4781
private let serverURL = URL(string: "http://127.0.0.1:\(serverPort)/")!
private let healthURL = "http://127.0.0.1:\(serverPort)/api/info"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var statusIcon: NSImageView!
    private var statusLabel: NSTextField!
    private var hintLabel: NSTextField!
    private var openButton: NSButton!
    private var stopButton: NSButton!
    private var serverProcess: Process?
    private var serverOwned = false
    private var isRunning = false
    private var isQuitting = false
    private var didOpenBrowser = false
    private var projectURL: URL?
    private var logHandle: FileHandle?
    private var signalSources: [DispatchSourceSignal] = []
    private let workQueue = DispatchQueue(label: "local.sleep-alex.launch", qos: .userInitiated)

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenu()
        setupSignalHandlers()
        projectURL = findProjectURL()
        buildWindow()

        if let projectURL {
            startDiary(projectURL: projectURL)
        } else {
            failStartup(
                "Не найдена папка проекта.",
                detail: "Приложение должно лежать в папке проекта рядом с server.mjs и start.command. Верните его туда или запустите start.command."
            )
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isQuitting = true
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        isQuitting = true
        stopServerProcess()
        logHandle?.closeFile()
        logHandle = nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }

    /* ---------- Меню ---------- */

    private func setupSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler {
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func setupMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem(title: "Контроль сна", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "Контроль сна")
        let openItem = NSMenuItem(title: "Открыть дневник", action: #selector(openDiaryAction), keyEquivalent: "o")
        openItem.target = self
        appMenu.addItem(openItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Выйти", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let windowMenuItem = NSMenuItem(title: "Окно", action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: "Окно")
        let closeItem = NSMenuItem(title: "Закрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        closeItem.target = nil
        windowMenu.addItem(closeItem)
        let minimizeItem = NSMenuItem(title: "Свернуть", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        minimizeItem.target = nil
        windowMenu.addItem(minimizeItem)
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private func buildWindow() {
        let contentWidth: CGFloat = 480
        let contentHeight: CGFloat = 300
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Контроль сна"
        window.isReleasedWhenClosed = false
        window.center()

        let content = window.contentView!

        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 64).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let titleLabel = NSTextField(labelWithString: "Контроль сна")
        titleLabel.font = NSFont.systemFont(ofSize: 24, weight: .semibold)
        let subtitleLabel = NSTextField(labelWithString: "Локальный дневник сна")
        subtitleLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        let titleStack = NSStackView(views: [titleLabel, subtitleLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2
        let header = NSStackView(views: [iconView, titleStack])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 14

        statusIcon = NSImageView()
        if let symbol = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil) {
            let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            statusIcon.image = symbol.withSymbolConfiguration(configuration)
        }
        statusIcon.translatesAutoresizingMaskIntoConstraints = false
        statusIcon.widthAnchor.constraint(equalToConstant: 12).isActive = true
        statusIcon.heightAnchor.constraint(equalToConstant: 12).isActive = true

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.font = NSFont.systemFont(ofSize: 14, weight: .medium)

        let statusRow = NSStackView(views: [statusIcon, statusLabel])
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = 7

        let addressLabel = NSTextField(labelWithString: "http://127.0.0.1:\(serverPort)/")
        addressLabel.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        addressLabel.textColor = .secondaryLabelColor

        hintLabel = NSTextField(wrappingLabelWithString: "")
        hintLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.maximumNumberOfLines = 4
        hintLabel.preferredMaxLayoutWidth = 428
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.widthAnchor.constraint(equalToConstant: 428).isActive = true

        let infoStack = NSStackView(views: [statusRow, addressLabel, hintLabel])
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 4
        infoStack.setCustomSpacing(3, after: statusRow)
        infoStack.setCustomSpacing(10, after: addressLabel)

        openButton = NSButton(title: "Открыть дневник", target: self, action: #selector(openDiaryAction))
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"
        stopButton = NSButton(title: "Остановить и выйти", target: self, action: #selector(quitAction))
        stopButton.bezelStyle = .rounded
        let buttons = NSStackView(views: [openButton, stopButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 10

        let mainStack = NSStackView(views: [header, infoStack, buttons])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 16
        mainStack.setCustomSpacing(18, after: infoStack)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 26),
            mainStack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            mainStack.widthAnchor.constraint(equalToConstant: 428),
            mainStack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20)
        ])

        setStarting()
        window.makeKeyAndOrderFront(nil)
    }

    /* ---------- Состояния окна ---------- */

    private func setStatus(_ text: String, color: NSColor) {
        statusLabel.stringValue = text
        statusIcon.contentTintColor = color
    }

    private func setStarting() {
        isRunning = false
        setStatus("Запускаем дневник…", color: .systemOrange)
        hintLabel.stringValue = "Обычно запуск занимает пару секунд."
        openButton.isEnabled = false
        stopButton.title = "Закрыть"
    }

    private func setRunning(owned: Bool) {
        isRunning = true
        serverOwned = owned
        if owned {
            setStatus("Дневник работает", color: .systemGreen)
            hintLabel.stringValue = "Окно можно закрыть — дневник продолжит работать. Остановить сервер: кнопка «Остановить и выйти» или ⌘Q."
            stopButton.title = "Остановить и выйти"
        } else {
            setStatus("Дневник уже запущен отдельно", color: .systemGreen)
            hintLabel.stringValue = "Сервер уже был запущен через Терминал. Приложение его не останавливает — закрой сервер там, когда закончишь."
            stopButton.title = "Закрыть приложение"
        }
        openButton.isEnabled = true
        if !didOpenBrowser {
            didOpenBrowser = true
            openBrowser()
        }
    }

    private func setFailed(_ message: String) {
        isRunning = false
        setStatus("Не удалось запустить", color: .systemRed)
        hintLabel.stringValue = message
        openButton.isEnabled = false
        stopButton.title = "Закрыть"
    }

    private func failStartup(_ message: String, detail: String? = nil) {
        guard !isQuitting else { return }
        serverProcess = nil
        serverOwned = false
        setFailed(message)
        if let detail, !detail.isEmpty {
            showAlert(title: "Не удалось запустить дневник", text: detail)
        }
    }

    private func showAlert(title: String, text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "Понятно")
        if window.isVisible {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    /* ---------- Запуск сервера ---------- */

    private func startDiary(projectURL: URL) {
        setStarting()
        workQueue.async { [weak self] in
            guard let self else { return }

            if self.isServerRunning() {
                DispatchQueue.main.async {
                    guard !self.isQuitting else { return }
                    self.serverOwned = false
                    self.setRunning(owned: false)
                }
                return
            }

            guard let nodeURL = self.findNode() else {
                DispatchQueue.main.async {
                    self.failStartup(
                        "Не найден Node.js 22 или новее.",
                        detail: "Установите Node.js 22 или новее с сайта nodejs.org. Можно также попробовать start.command — он покажет подсказку."
                    )
                }
                return
            }

            let vite = projectURL.appendingPathComponent("node_modules/vite/bin/vite.js").path
            let build = self.runCapture(nodeURL.path, [vite, "build", projectURL.path, "--logLevel", "warn"])
            let built = projectURL.appendingPathComponent("dist/index.html").path
            if build.status != 0 && !FileManager.default.fileExists(atPath: built) {
                DispatchQueue.main.async {
                    self.failStartup("Не удалось собрать приложение.", detail: "Один раз запустите start.command — он установит всё нужное.")
                }
                return
            }

            DispatchQueue.main.async {
                guard !self.isQuitting else { return }
                self.launchServer(nodeURL: nodeURL, projectURL: projectURL)
            }
        }
    }

    private func launchServer(nodeURL: URL, projectURL: URL) {
        let process = Process()
        process.executableURL = nodeURL
        process.arguments = [projectURL.appendingPathComponent("server.mjs").path]
        process.currentDirectoryURL = projectURL
        var environment = ProcessInfo.processInfo.environment
        environment["NO_OPEN"] = "1"
        environment["PORT"] = String(serverPort)
        process.environment = environment

        if let logHandle = openLogFile() {
            process.standardOutput = logHandle
            process.standardError = logHandle
        }

        do {
            try process.run()
        } catch {
            failStartup("Не удалось запустить Node.js.", detail: "Ошибка: \(error.localizedDescription)")
            return
        }

        serverProcess = process
        serverOwned = true
        waitForServer(process)
    }

    private func waitForServer(_ process: Process) {
        workQueue.async { [weak self] in
            guard let self else { return }
            let deadline = Date().addingTimeInterval(12)

            while Date() < deadline {
                if self.isServerRunning() {
                    let stillRunning = process.isRunning
                    DispatchQueue.main.async {
                        guard !self.isQuitting else { return }
                        if stillRunning {
                            self.setRunning(owned: true)
                        } else {
                            self.serverProcess = nil
                            self.serverOwned = false
                            self.setRunning(owned: false)
                        }
                    }
                    return
                }
                if !process.isRunning { break }
                Thread.sleep(forTimeInterval: 0.15)
            }

            if process.isRunning {
                process.terminate()
                let stopDeadline = Date().addingTimeInterval(1.5)
                while process.isRunning && Date() < stopDeadline {
                    usleep(20_000)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }

            let log = self.readLogTail()
            DispatchQueue.main.async {
                guard !self.isQuitting else { return }
                self.serverProcess = nil
                self.serverOwned = false
                self.setFailed("Сервер не запустился. Попробуйте start.command.")
                let detail = log.isEmpty
                    ? "Сервер не ответил за 12 секунд. Попробуйте запустить start.command — если он сработает, значит проблема в приложении."
                    : "Сервер завершился с ошибкой. Последние строки лога:\n\n\(log.suffix(1200))"
                self.showAlert(title: "Не удалось запустить дневник", text: detail)
            }
        }
    }

    private func stopServerProcess() {
        guard serverOwned, let process = serverProcess else { return }
        if process.isRunning {
            process.terminate()
            let deadline = Date().addingTimeInterval(3)
            while process.isRunning && Date() < deadline {
                usleep(20_000)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        serverProcess = nil
        serverOwned = false
    }

    private func openBrowser() {
        NSWorkspace.shared.open(serverURL)
    }

    /* ---------- Поиск проекта, Node.js, проверка сервера ---------- */

    private func findProjectURL() -> URL? {
        var candidates = [Bundle.main.bundleURL.deletingLastPathComponent()]
        if let fallback = Bundle.main.object(forInfoDictionaryKey: "ProjectPath") as? String, !fallback.isEmpty {
            candidates.append(URL(fileURLWithPath: fallback, isDirectory: true))
        }
        for candidate in candidates {
            let server = candidate.appendingPathComponent("server.mjs")
            let html = candidate.appendingPathComponent("index.html")
            if FileManager.default.fileExists(atPath: server.path),
               FileManager.default.fileExists(atPath: html.path) {
                return candidate
            }
        }
        return nil
    }

    private func findNode() -> URL? {
        let candidates = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            if let major = nodeMajorVersion(path), major >= 22 {
                return URL(fileURLWithPath: path)
            }
        }

        let shell = runCapture("/bin/zsh", ["-lc", "command -v node"])
        if shell.status == 0 {
            for line in shell.output.split(separator: "\n").map(String.init) {
                let path = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if path.hasPrefix("/"),
                   FileManager.default.isExecutableFile(atPath: path),
                   let major = nodeMajorVersion(path),
                   major >= 22 {
                    return URL(fileURLWithPath: path)
                }
            }
        }
        return nil
    }

    private func nodeMajorVersion(_ path: String) -> Int? {
        let result = runCapture(path, ["-p", "process.versions.node"])
        guard result.status == 0 else { return nil }
        let version = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = version.split(separator: ".").first, let major = Int(first) else { return nil }
        return major
    }

    private func isServerRunning() -> Bool {
        let result = runCapture("/usr/bin/curl", [
            "-sS",
            "--noproxy", "*",
            "--max-time", "1",
            "--connect-timeout", "0.4",
            "-H", "X-Diary-Request: 1",
            healthURL
        ])
        return result.status == 0 && result.output.contains("\"app\":\"sleep-alex\"")
    }

    @discardableResult
    private func runCapture(_ executable: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return (-1, "")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    /* ---------- Лог сервера ---------- */

    private func logDirectoryURL() -> URL? {
        guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else {
            return nil
        }
        return library.appendingPathComponent("Logs/SleepAlex", isDirectory: true)
    }

    private func logFileURL() -> URL? {
        logDirectoryURL()?.appendingPathComponent("server.log")
    }

    private func openLogFile() -> FileHandle? {
        guard let directory = logDirectoryURL(), let file = logFileURL() else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: nil)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 0)
            logHandle?.closeFile()
            logHandle = handle
            return handle
        } catch {
            return nil
        }
    }

    private func readLogTail() -> String {
        guard let file = logFileURL(), let data = try? Data(contentsOf: file) else { return "" }
        let text = String(decoding: data.suffix(4000), as: UTF8.self)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /* ---------- Действия ---------- */

    @objc private func openDiaryAction() {
        guard isRunning else { return }
        openBrowser()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }
}

let application = NSApplication.shared
let applicationDelegate = AppDelegate()
application.delegate = applicationDelegate
application.setActivationPolicy(.regular)
application.run()
