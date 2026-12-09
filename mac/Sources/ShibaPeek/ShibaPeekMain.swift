import AppKit
import SwiftUI
import Combine

@main @MainActor
enum ShibaPeekMain {
    static func main() {
        let args = CommandLine.arguments
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if args.contains("--probe") {
            let client = CodexDesktopIPCClient(initialTargets: ThreadCatalog.recentTargets(), nativeFallback: true)
            client.connect()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                let statuses = Dictionary(grouping: client.activeThreads, by: { String(describing: $0.status) }).mapValues(\.count)
                let result: [String: Any] = ["connected": client.isConnected, "status": client.status.title, "remoteApprovalHosts": client.remoteApprovalHosts, "threadCount": client.activeThreads.count, "states": statuses, "attentionHooksObserved": client.attentionAvailable]
                if let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
                client.stop()
                app.terminate(nil)
            }
            app.run()
            return
        }
        if let index = args.firstIndex(of: "--render"), args.count > index + 1 {
            renderPreview(path: args[index + 1])
            return
        }
        if let index = args.firstIndex(of: "--render-icon"), args.count > index + 1 {
            let renderer = ImageRenderer(content: ShibaArt(icon: true).frame(width: 512, height: 512))
            renderer.scale = 2
            if let image = renderer.cgImage,
               let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: args[index + 1]))
            }
            return
        }
        // A second launch restores the existing instance rather than adding pets.
        if let bundleID = Bundle.main.bundleIdentifier,
           let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            existing.activate(options: [])
            return
        }
        let delegate = PetAppDelegate()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }

    private static func renderPreview(path: String) {
        // The task card embeds a native AppKit button. Capture the hosting view so
        // the preview includes that control together with the SwiftUI artwork.
        let bounds = CGRect(x: 0, y: 0, width: 844, height: 418)
        let host = NSHostingView(rootView: PreviewSheet().frame(width: bounds.width, height: bounds.height))
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.frame = bounds
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        host.cacheDisplay(in: bounds, to: bitmap)
        if let data = bitmap.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("Rendered preview")
        }
    }
}

@MainActor
final class PetAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var copilotPoll: Task<Void, Never>?
    private var client: CodexDesktopIPCClient?
    private var taskSubscriptions = Set<AnyCancellable>()
    private var model: PetModel!
    private var petWindow: PetWindow!
    private var item: NSStatusItem!
    private weak var previewItem: NSMenuItem?
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = PetModel()
        let usage = UsageTelemetry.installed()
        model.usage = usage
        usage.heartbeat()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak usage] _ in
            MainActor.assumeIsolated { usage?.heartbeat() }
        }
        RunLoop.main.add(timer, forMode: .common)
        let reminders = ReleaseReminders(preview: ReleaseReminders.localPreview(arguments: CommandLine.arguments))
        petWindow = PetWindow(model: model, releaseReminders: reminders)
        petWindow.orderFrontRegardless()
        setupMenu()
        petWindow.releaseReminders.start()
        if CommandLine.arguments.contains("--shiba-update-rolled-back") { reminders.showRecovery() }
        observeTaskStatus(for: model)
        model.$threads.combineLatest(model.$connected, model.$taskSource, model.$demo).sink { [weak self] threads, connected, source, demo in
            guard let self, let button = item.button else { return }
            button.title = PetTaskBadge(threads: threads, connected: connected, enabled: source != .off, demo: demo).menuSuffix
            button.toolTip = statusTip(for: source, connected: connected)
            previewItem?.isHidden = source == .off
        }.store(in: &subscriptions)
    }

    func observeTaskStatus(for pet: PetModel, readCopilot: ((Date) async -> [CodexThreadActivity]?)? = nil,
                           makeClient: (@MainActor () -> CodexDesktopIPCClient)? = nil) {
        pet.$taskSource.removeDuplicates().sink { [weak self, weak pet] source in
            guard let self, let pet else { return }
            self.configureMonitoring(source, pet: pet, readCopilot: readCopilot, makeClient: makeClient ?? {
                CodexDesktopIPCClient(initialTargets: ThreadCatalog.recentTargets(), nativeFallback: true,
                                      completedSince: pet.completionTrackingSince)
            })
        }.store(in: &subscriptions)
    }

    private func configureMonitoring(_ source: TaskSource, pet: PetModel,
                                     readCopilot: ((Date) async -> [CodexThreadActivity]?)?,
                                     makeClient: @MainActor () -> CodexDesktopIPCClient) {
        taskSubscriptions.removeAll()
        client?.stop()
        client = nil
        copilotPoll?.cancel()
        copilotPoll = nil
        guard source != .off else { return }
        if source == .copilot {
            let reader = CopilotActivityReader()
            let since = pet.completionTrackingSince
            copilotPoll = Task { [weak pet] in
                while !Task.isCancelled {
                    let rows: [CodexThreadActivity]?
                    if let readCopilot { rows = await readCopilot(since) }
                    else { rows = await reader.snapshot(completedSince: since) }
                    guard !Task.isCancelled, let pet, pet.taskSource == .copilot else { return }
                    let available = rows != nil
                    if pet.connected != available { pet.connected = available }
                    pet.receiveTaskSnapshot(rows ?? [])
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            return
        }
        let monitor = makeClient()
        client = monitor
        pet.$devBoxAlias.removeDuplicates().sink { [weak monitor] in monitor?.selectDevBox($0) }.store(in: &taskSubscriptions)
        monitor.$activeThreads.sink { [weak pet] in pet?.receiveTaskSnapshot($0) }.store(in: &taskSubscriptions)
        monitor.$isConnected.assign(to: \.connected, on: pet).store(in: &taskSubscriptions)
        monitor.$status.map(Optional.some).assign(to: \.connectionStatus, on: pet).store(in: &taskSubscriptions)
        monitor.$attentionAvailable.assign(to: \.attentionAvailable, on: pet).store(in: &taskSubscriptions)
        monitor.connect()
    }
    func applicationWillTerminate(_ notification: Notification) {
        client?.stop()
        model?.usage?.noteRunning()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let game = petWindow.fetchGame { game.present() } else { petWindow.orderFrontRegardless() }
        return false
    }
    private func setupMenu() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = PetMenuIcon.image()
        rebuildStatusMenu()
        NotificationCenter.default.publisher(for: .shibaLanguageDidChange).sink { [weak self] _ in
            self?.rebuildStatusMenu()
        }.store(in: &subscriptions)
    }

    private func statusTip(for source: TaskSource, connected: Bool) -> String {
        if source == .off { return L10n.text("柴犬桌宠", "Shiba Peek") }
        return connected ? source.connectedText : source.waitingText
    }

    private func rebuildStatusMenu() {
        let menu = petWindow.makePetMenu(includeLanguage: false)
        menu.addItem(.separator())
        add(L10n.text("显示桌宠", "Show pet"), #selector(toggleVisible), to: menu)
        let demoItem = NSMenuItem(title: L10n.text("预览动作", "Preview states"), action: nil, keyEquivalent: "")
        let demo = NSMenu()
        let states: [(String, PetMood)] = [
            (L10n.text("安静趴着", "Resting"), .idle), (L10n.text("正在工作", "Working"), .working),
            (L10n.text("3 个任务需要你", "3 tasks need you"), .attention), (L10n.text("完成 ✅", "Done ✅"), .complete),
        ]
        for (title, state) in states {
            let i = NSMenuItem(title: title, action: #selector(startDemo(_:)), keyEquivalent: "")
            i.representedObject = state.rawValue; i.target = self; demo.addItem(i)
        }
        add(L10n.text("实时状态", "Live status"), #selector(stopDemo), to: demo)
        demo.delegate = self
        demoItem.submenu = demo; menu.addItem(demoItem)
        menu.addItem(.separator())
        petWindow.addLanguage(to: menu)
        add(L10n.text("退出", "Quit Shiba Peek"), #selector(quit), to: menu, key: "q")
        previewItem = demoItem
        demoItem.isHidden = model.taskSource == .off
        item.button?.toolTip = statusTip(for: model.taskSource, connected: model.connected)
        menu.delegate = self
        item.menu = menu
    }
    private func add(_ title: String, _ action: Selector, to menu: NSMenu, key: String = "") {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self; menu.addItem(i)
    }
    func menuWillOpen(_ menu: NSMenu) {
        petWindow.cancelPendingHeadTap()
        model.cancelHeadPat()
        model.soloIdle.interrupt()
        petWindow.refreshUsage(in: menu)
        petWindow.refreshDevBoxSetting(in: menu)
        for item in menu.items {
            (item.view as? PetModeControl)?.refresh(selected: petWindow.currentMode)
            (item.view as? PetChoiceControl)?.refresh()
            (item.view as? PetScaleControl)?.refresh()
            switch item.action {
            case #selector(toggleVisible): item.state = (petWindow.isVisible || petWindow.fetchGame != nil) ? .on : .off
            case #selector(startDemo(_:)): item.state = (item.representedObject as? String) == model.demo?.rawValue ? .on : .off
            case #selector(stopDemo): item.state = model.demo == nil ? .on : .off
            default: break
            }
        }
    }
    @objc private func toggleVisible() {
        if petWindow.isVisible || petWindow.fetchGame != nil {
            petWindow.fetchGame?.close()
            petWindow.orderOut(nil)
            model.usage?.record(.hide)
        } else {
            petWindow.orderFrontRegardless()
            model.usage?.record(.show)
        }
    }
    @objc private func startDemo(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String { model.demonstrate(PetMood(rawValue: raw)) }
    }
    @objc private func stopDemo() {
        model.demonstrate(nil)
    }
    @objc private func quit() { model.usage?.record(.quit); NSApplication.shared.terminate(nil) }
}

struct PreviewSheet: View {
    private let model: PetModel

    init() {
        let sample = PetModel(preferences: nil, taskStatusEnabled: true)
        sample.reduceMotion = true
        sample.selectCoat(.white)
        sample.edge = .right
        sample.openTasks()
        sample.connected = true
        sample.attentionAvailable = true
        sample.threads = [
            CodexThreadActivity(id: "preview-approval", title: L10n.text("检查应用更新", "Check for app updates"), cwd: nil,
                                status: .awaitingApproval, work: nil, turnStartedAt: nil,
                                turnCompletedAt: nil, updatedAt: nil),
            CodexThreadActivity(id: "preview-running", title: L10n.text("整理设计稿", "Organize design files"), cwd: nil,
                                status: .running, work: nil, turnStartedAt: nil,
                                turnCompletedAt: nil, updatedAt: nil)
        ]
        model = sample
    }

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 18) {
                Text(L10n.text("画家小黑柴", "The little Shiba artist")).font(.title2.bold())
                ForEach(HeadPose.allCases, id: \.self) { pose in
                    HStack {
                        Text(pose == .rest ? L10n.text("平时", "Resting") : (pose == .hover ? L10n.text("悬停", "On hover") : L10n.text("桌面停驻", "On the desktop")))
                        Spacer()
                        ShibaArt(pose: pose).frame(width: pose.size.width, height: pose.size.height)
                            .offset(x: pose.size.width - pose.exposedWidth - (pose == .full ? 7 : 0))
                    }
                    .padding(.leading, 14).frame(height: pose == .full ? 78 : 62)
                    .background(Color(red: 0.89, green: 0.92, blue: 0.90)).clipped()
                }
            }.frame(width: 272)
            PetScene(model: model).frame(width: model.size.width, height: model.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.96, green: 0.95, blue: 0.93))
        .environment(\.colorScheme, .light)
    }
}
