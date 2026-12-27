import AppKit
import Combine
#if !DASHBOARD_TEST
import Sparkle
#endif

// Sparkle owns the persisted opt-in. No second copy lives in the cat settings.
@MainActor final class Updates: ObservableObject {
    @Published private(set) var canCheck = false
    @Published private(set) var automatic = false
    var language: () -> AppLanguage = { .english }

    #if !DASHBOARD_TEST
    private lazy var driver = UpdateDriver { [weak self] in self?.language() ?? .english }
    private var updater: SPUUpdater?

    func start() {
        guard updater == nil else { return }
        let engine = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                                userDriver: driver, delegate: nil)
        do { try engine.start() }
        catch { driver.showUpdaterError(error, acknowledgement: {}); return }
        updater = engine
        engine.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        engine.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
    }

    func setAutomatic(_ value: Bool) {
        updater?.automaticallyChecksForUpdates = value
    }

    func check() {
        guard canCheck else { return }
        updater?.checkForUpdates()
    }
    #else
    private(set) var checks = 0
    func start() { canCheck = true }
    func setAutomatic(_ value: Bool) { automatic = value }
    func check() { if canCheck { checks += 1 } }
    #endif
}

#if !DASHBOARD_TEST
// Only the presentation is custom. Sparkle verifies the signed feed and
// archive, performs installation, and coordinates normal app termination.
@MainActor private final class UpdateDriver: NSObject, SPUUserDriver {
    private let language: () -> AppLanguage
    private var prompt: NSAlert?
    private var actions: [() -> Void] = []
    private var approved = false

    init(language: @escaping () -> AppLanguage) { self.language = language }

    private func text(_ en: String, _ zh: String) -> String { language().text(en, zh) }

    private func present(_ title: String, _ detail: String = "",
                         _ buttons: [(String, () -> Void)] = []) {
        close()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        for (index, pair) in buttons.enumerated() {
            let button = alert.addButton(withTitle: pair.0)
            button.tag = index
            button.target = self
            button.action = #selector(selectButton(_:))
            if buttons.count == 1 {
                button.keyEquivalent = pair.0 == text("Cancel","取消") ? "\u{1b}" : "\r"
            } else {
                button.keyEquivalent = index == 1 ? "\u{1b}" : ""
            }
            actions.append(pair.1)
        }
        if buttons.isEmpty {
            let progress = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 240, height: 12))
            progress.startAnimation(nil)
            alert.accessoryView = progress
        }
        prompt = alert
        alert.layout()
        if buttons.isEmpty { alert.buttons.forEach { $0.isHidden = true } }
        alert.window.level = .floating
        alert.window.center()
        if NSApp.isActive { alert.window.makeKeyAndOrderFront(nil) }
        else { alert.window.orderFrontRegardless() }
    }

    @objc private func selectButton(_ button: NSButton) {
        guard let prompt, prompt.buttons.contains(button), actions.indices.contains(button.tag) else { return }
        let action = actions[button.tag]
        close()
        action()
    }

    private func close() {
        prompt?.window.orderOut(nil)
        prompt = nil
        actions.removeAll()
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        func respond(_ allow: Bool) {
            reply(SUUpdatePermissionResponse(automaticUpdateChecks: allow, sendSystemProfile: false))
        }
        present(text("Check for Purrsor updates automatically?", "自动检查 Purrsor 更新？"),
                text("Check GitHub once a day. You decide when to install.", "每天向 GitHub 检查一次，由你决定何时安装。"),
                [(text("Allow", "允许"), { respond(true) }), (text("Not Now", "暂不开启"), { respond(false) })])
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        present(text("Checking for updates…", "正在检查更新…"), "", [(text("Cancel","取消"), cancellation)])
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        approved = false
        let title = text("Purrsor \(item.displayVersionString) is available", "发现新版本 Purrsor \(item.displayVersionString)")
        guard !item.isInformationOnlyUpdate else {
            present(title, "", [(text("OK", "好"), { reply(.dismiss) })])
            return
        }
        present(title, text("Purrsor will download and verify the update, then reopen with your settings.",
                            "下载并校验后，Purrsor 会重新打开，保留你的设置。"),
                [(text("Install and Relaunch", "安装并重新打开"), { [weak self] in
                    self?.approved = true
                    reply(.install)
                }), (text("Later", "稍后"), { reply(state.stage == .installing ? .skip : .dismiss) })])
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        present(text("Downloading Purrsor…", "正在下载 Purrsor…"), "", [(text("Cancel","取消"), { [weak self] in
            self?.approved = false
            cancellation()
        })])
    }

    func showDownloadDidStartExtractingUpdate() {
        present(text("Preparing update…", "正在准备更新…"))
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let install = approved
        approved = false
        reply(install ? .install : .skip)
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool,
                              retryTerminatingApplication retry: @escaping () -> Void) {
        if !terminated {
            present(text("Installing Purrsor…", "正在安装 Purrsor…"), "", [(text("Retry", "重试"), retry)])
        }
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let reason = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber
        let current = reason?.int32Value == SPUNoUpdateFoundReason.onLatestVersion.rawValue
                   || reason?.int32Value == SPUNoUpdateFoundReason.onNewerThanLatestVersion.rawValue
        let message = current ? text("Purrsor is up to date", "Purrsor 已是最新版本")
                              : text("No compatible update is available", "暂无适用于这台 Mac 的更新")
        present(message, "", [(text("OK","好"), acknowledgement)])
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        approved = false
        let code = (error as NSError).code
        let reason: String
        switch code {
        case 1003, 1005:
            reason = text("Move Purrsor to Applications and reopen it before updating.",
                          "请将 Purrsor 拖到「应用程序」，从那里重新打开后再检查更新。")
        case 1002, 2001:
            reason = text("Check your connection and try again later.", "请检查网络连接，稍后再试。")
        case 3001, 3002:
            reason = text("The update could not be verified. Installation stopped.",
                          "无法验证更新的签名，已停止安装。")
        default:
            reason = text("Please try again later. Error \(code).", "请稍后重试。错误代码 \(code)。")
        }
        present(text("Couldn’t update Purrsor", "Purrsor 更新失败"), reason,
                [(text("OK","好"), acknowledgement)])
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        close()
        acknowledgement()
    }

    func dismissUpdateInstallation() { approved = false; close() }
    func showUpdateInFocus() { prompt?.window.makeKeyAndOrderFront(nil) }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showExtractionReceivedProgress(_ progress: Double) {}
}
#endif
