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
                let result: [String: Any] = ["connected": client.isConnected, "status": client.status, "threadCount": client.activeThreads.count, "states": statuses, "attentionHooksObserved": client.attentionAvailable]
                if let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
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
final class PetAppDelegate: NSObject, NSApplicationDelegate {
    private var client: CodexDesktopIPCClient?
    private var taskSubscriptions = Set<AnyCancellable>()
    private var model: PetModel!
    private var petWindow: PetWindow!
    private var item: NSStatusItem!
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = PetModel()
        petWindow = PetWindow(model: model)
        petWindow.orderFrontRegardless()
        setupMenu()
        observeTaskStatus(for: model)
        model.$threads.combineLatest(model.$connected, model.$taskStatusEnabled, model.$demo).sink { [weak self] threads, connected, enabled, demo in
            guard let button = self?.item.button else { return }
            button.title = PetTaskBadge(threads: threads, connected: connected, enabled: enabled, demo: demo).menuSuffix
            button.toolTip = enabled ? (connected ? "Shiba Peek · 已连接 Codex" : "Shiba Peek · 正在连接 Codex") : "柴犬桌宠"
        }.store(in: &subscriptions)
    }

    func observeTaskStatus(for pet: PetModel, makeClient: @escaping @MainActor () -> CodexDesktopIPCClient = {
        CodexDesktopIPCClient(initialTargets: ThreadCatalog.recentTargets(), nativeFallback: true)
    }) {
        pet.$taskStatusEnabled.removeDuplicates().sink { [weak self, weak pet] enabled in
            guard let self, let pet else { return }
            self.configureMonitoring(enabled, pet: pet, makeClient: makeClient)
        }.store(in: &subscriptions)
    }

    private func configureMonitoring(_ enabled: Bool, pet: PetModel, makeClient: @MainActor () -> CodexDesktopIPCClient) {
        taskSubscriptions.removeAll()
        client?.stop()
        client = nil
        guard enabled else { return }
        let monitor = makeClient()
        client = monitor
        monitor.$activeThreads.assign(to: \.threads, on: pet).store(in: &taskSubscriptions)
        monitor.$isConnected.assign(to: \.connected, on: pet).store(in: &taskSubscriptions)
        monitor.$status.assign(to: \.connectionText, on: pet).store(in: &taskSubscriptions)
        monitor.$attentionAvailable.assign(to: \.attentionAvailable, on: pet).store(in: &taskSubscriptions)
        monitor.connect()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let game = petWindow.fetchGame { game.present() } else { petWindow.orderFrontRegardless() }
        return false
    }
    private func setupMenu() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = PetMenuIcon.image()
        let menu = NSMenu()
        let setting = petWindow.makeTaskSetting()
        menu.addItem(setting)
        menu.addItem(.separator())
        let title = menu.addItem(withTitle: "Shiba Peek", action: nil, keyEquivalent: "")
        model.$coat.sink { title.title = "Shiba Peek · " + $0.title }.store(in: &subscriptions)
        let placement = NSMenuItem(title: "停在桌面", action: #selector(togglePet), keyEquivalent: "")
        placement.target = self
        menu.addItem(placement)
        model.$presentation.sink { state in
            placement.title = state == .docked ? "停在桌面" : "回到屏幕边缘"
        }.store(in: &subscriptions)
        let roam = petWindow.makeRoamingItem()
        roam.target = self
        roam.action = #selector(toggleRoaming)
        menu.addItem(roam)
        model.$roaming.sink { roam.state = $0 ? .on : .off }.store(in: &subscriptions)
        let fetchItem = petWindow.makeFetchItem()
        menu.addItem(fetchItem)
        petWindow.fetchModeChanged = { fetchItem.title = $0 ? "结束接球" : "接球" }
        let napItem = petWindow.makeNapItem()
        menu.addItem(napItem)
        model.$napFrame.map { $0 > 0 }.removeDuplicates().sink { napItem.title = $0 ? "叫醒柴犬" : "打个盹" }.store(in: &subscriptions)
        add("贴在屏幕左边", #selector(dockLeft), to: menu)
        add("贴在屏幕右边", #selector(dockRight), to: menu)
        add("显示 / 隐藏", #selector(toggleVisible), to: menu)
        menu.addItem(.separator())
        let demoItem = NSMenuItem(title: "预览动作", action: nil, keyEquivalent: "")
        let demo = NSMenu()
        for (title, state) in [("安静趴着", PetMood.idle), ("正在工作", .working), ("3 个任务需要你", .attention), ("完成 ✅", .complete)] {
            let i = NSMenuItem(title: title, action: #selector(startDemo(_:)), keyEquivalent: "")
            i.representedObject = state.rawValue; i.target = self; demo.addItem(i)
        }
        add("返回实时状态", #selector(stopDemo), to: demo)
        demoItem.submenu = demo; menu.addItem(demoItem)
        menu.addItem(.separator())
        add("退出", #selector(quit), to: menu, key: "q")
        model.$taskStatusEnabled.sink { enabled in
            setting.state = enabled ? .on : .off
            demoItem.isHidden = !enabled
        }.store(in: &subscriptions)
        item.menu = menu
    }
    private func add(_ title: String, _ action: Selector, to menu: NSMenu, key: String = "") {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self; menu.addItem(i)
    }
    @objc private func togglePet() {
        petWindow.fetchGame?.close()
        if model.isOnDesktop { model.dock() } else { model.stayOnDesktop() }
        petWindow.orderFrontRegardless()
    }
    @objc private func toggleRoaming() {
        petWindow.fetchGame?.close()
        model.toggleRoaming()
        petWindow.orderFrontRegardless()
    }
    @objc private func dockLeft() { petWindow.fetchGame?.close(); model.dock(.left) }
    @objc private func dockRight() { petWindow.fetchGame?.close(); model.dock(.right) }
    @objc private func toggleVisible() {
        if petWindow.isVisible || petWindow.fetchGame != nil {
            petWindow.fetchGame?.close()
            petWindow.orderOut(nil)
        } else {
            petWindow.orderFrontRegardless()
        }
    }
    @objc private func startDemo(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String { model.demonstrate(PetMood(rawValue: raw)) }
    }
    @objc private func stopDemo() {
        model.demo = nil
    }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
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
            CodexThreadActivity(id: "preview-approval", title: "检查应用更新", cwd: nil,
                                status: .awaitingApproval, work: nil, turnStartedAt: nil,
                                turnCompletedAt: nil, updatedAt: nil),
            CodexThreadActivity(id: "preview-running", title: "整理设计稿", cwd: nil,
                                status: .running, work: nil, turnStartedAt: nil,
                                turnCompletedAt: nil, updatedAt: nil)
        ]
        model = sample
    }

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 18) {
                Text("画家小黑柴").font(.title2.bold())
                ForEach(HeadPose.allCases, id: \.self) { pose in
                    HStack {
                        Text(pose == .rest ? "平时" : (pose == .hover ? "悬停" : "桌面停驻"))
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
