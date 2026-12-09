import SwiftUI

struct PetScene: View {
    @ObservedObject var model: PetModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            if model.showPanel {
                SessionCard(model: model)
                    .frame(width: model.cardRect.width, height: model.cardRect.height)
                    .position(x: model.cardRect.midX, y: model.size.height - model.cardRect.midY)
                    .transition(.opacity.combined(with: .offset(x: model.edge == .right ? 15 : -15)))
            }
            Group {
                if model.roaming {
                    Image(decorative: model.roamingBitmap.cgImage!, scale: 3)
                        .interpolation(.high).resizable()
                        .overlay {
                            if let blink = model.blink, model.ledgeFrame == nil, model.rimBlend == nil {
                                WalkBlinkOverlay(coat: model.coat, frame: model.walkFrame, blink: blink)
                            }
                        }
                } else if model.pose == .full && model.napFrame > 0 {
                    Image(decorative: HeadArtwork.napSprite(coat: model.coat, frame: model.napFrame, mirrored: model.walkMirrored).cgImage!, scale: 3)
                        .interpolation(.high).resizable()
                        .overlay { if let frame = model.sleepMarksFrame { SleepMarks(frame: frame, mirrored: model.walkMirrored) } }
                } else if let start = model.headPatStartedAt {
                    TimelineView(.animation(minimumInterval: 1 / 60, paused: model.reduceMotion)) { _ in
                        HeadPatArtwork(coat: model.coat, elapsed: ProcessInfo.processInfo.systemUptime - start,
                                       reducedMotion: model.reduceMotion, showHand: model.showPatHand,
                                       mirrored: model.walkMirrored)
                    }
                } else {
                    ShibaArt(pose: model.pose, coat: model.coat, tailFrame: model.tailMotion.atlasFrame, blink: model.blink, gaze: model.gaze, headTilt: model.artworkTilt)
                }
            }
                .frame(width: model.petRect.width, height: model.petRect.height)
                .scaleEffect(x: model.walkMirrored ? -1 : 1, y: model.roaming && model.walkInverted ? -1 : 1)
                .contentShape(Rectangle())
                .onTapGesture { model.tap() }
                .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                    .onChanged { value in
                        model.window?.drag(to: NSEvent.mouseLocation, translation: value.translation)
                    }
                    .onEnded { _ in model.window?.finishDrag(at: NSEvent.mouseLocation) })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([model.coat.title, model.statusLabel, model.headPatStartedAt == nil ? nil : L10n.text("正在被拍脑袋", "Getting a head pat")]
                    .compactMap { $0 }.joined(separator: L10n.text("，", ", ")))
                .accessibilityAction(named: Text(L10n.text("桌宠设置", "Pet settings"))) { model.window?.showPetMenu() }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.tap() }
                .accessibilityActions {
                    if model.canPatHead { Button(L10n.text("拍拍脑袋", "Pat Shiba’s head")) { model.startHeadPat(showHand: false) } }
                    if model.taskStatusEnabled { Button(L10n.text("查看任务", "View tasks")) { model.openTasks() } }
                }
                .accessibilityAction(named: Text(L10n.text("回到屏幕边缘", "Dock to edge"))) { model.dock() }
                .position(x: model.petRect.midX, y: model.size.height - model.petRect.midY)
                .help(model.statusLabel + " · " + model.faceAction + (model.canPatHead ? L10n.text(" · 双击脑袋轻拍", " · Double-click to pat Shiba’s head") : ""))

            if model.mood != .idle {
                StatusBubble(mood: model.mood, number: model.badgeNumber, belowPet: model.roaming && model.badgeBelow)
                    .frame(width: model.badgeRect.width, height: model.badgeRect.height)
                    .onTapGesture { model.toggleTaskCard() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.toggleTaskCard() }
                    .help(model.showPanel ? L10n.text("收起任务卡片", "Collapse task card") : L10n.text("查看任务", "View tasks"))
                    .accessibilityLabel(model.statusLabel)
                    .position(x: model.badgeRect.midX, y: model.size.height - model.badgeRect.midY)
            }
        }
        .frame(width: model.size.width, height: model.size.height)
        .clipped()
        .animation(model.reduceMotion || model.dragging ? nil : .spring(response: 0.4, dampingFraction: 0.78), value: model.pose)
        .animation(model.reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.showPanel)
    }
}

private struct SleepMarks: View {
    let frame: Int
    let mirrored: Bool

    var body: some View {
        let sheet = HeadArtwork.image(mirrored ? "sleep-marks-left" : "sleep-marks").cgImage!
        let tile = CGRect(x: frame % 12 * 80, y: frame / 12 * 80, width: 80, height: 80)
        GeometryReader { area in
            Image(decorative: sheet.cropping(to: tile)!, scale: 3).interpolation(.high).resizable()
                .frame(width: area.size.width * 80 / 330, height: area.size.height * 80 / 189)
                .position(x: area.size.width * 176 / 330, y: area.size.height * 43 / 189)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct StatusBubble: View {
    let mood: PetMood
    var number = 0
    var belowPet = false
    private var bubbleColor: Color {
        switch mood {
        case .attention: return Color(red: 0.83, green: 0.33, blue: 0.17)
        case .complete: return Color(red: 0.16, green: 0.62, blue: 0.29)
        default: return .white
        }
    }
    var body: some View {
        VStack(spacing: -1) {
            Group {
                switch mood {
                case .attention:
                    Text(number > 99 ? "99+" : String(max(1, number)))
                        .font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.white)
                case .complete:
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                case .working:
                    HStack(spacing: 2) { ForEach(0..<3) { _ in Circle().fill(Color(red: 0.67, green: 0.43, blue: 0.25)).frame(width: 2.5, height: 2.5) } }
                case .disconnected:
                    Image(systemName: "wifi.slash").font(.system(size: 9)).foregroundStyle(.secondary)
                case .idle: EmptyView()
                }
            }
            .transaction { $0.animation = nil }
            .frame(maxWidth: .infinity)
            .frame(height: mood == .complete ? 21 : 16)
            .background(bubbleColor, in: RoundedRectangle(cornerRadius: mood == .complete ? 6 : 7))
            BubbleTail().fill(bubbleColor).frame(width: mood == .complete ? 5 : 6, height: mood == .complete ? 3 : 4)
        }
        .frame(width: mood == .complete ? 26 : nil, height: mood == .complete ? 24 : nil)
        .shadow(color: .black.opacity(0.10), radius: 4, y: 2)
        // The pet panel and the desktop game share the larger input target.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: mood == .complete ? (belowPet ? .top : .bottom) : .center)
        .contentShape(Rectangle())
    }
}

struct BubbleTail: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: .zero); p.addLine(to: CGPoint(x: r.maxX, y: 0))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.closeSubpath()
        return p
    }
}

struct SessionCard: View {
    @ObservedObject var model: PetModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(nsImage: PetMenuIcon.image())
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 16, height: 16)
                    .foregroundStyle(Color(red: 0.70, green: 0.38, blue: 0.20))
                Text(model.taskSource.title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Image(systemName: "minus")
                    .frame(width: 32, height: 28)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .overlay { CardActionControl(label: L10n.text("收起任务卡片", "Collapse task card"), onPress: model.dismissTasks) }
            }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
            Divider().opacity(0.4)
            if model.demo != nil {
                Text(L10n.text("演示模式", "Preview mode")).font(.system(size: 11, weight: .medium)).foregroundStyle(.orange).padding(.horizontal, 16).padding(.top, 8)
            }
            if !model.connected && model.demo == nil && model.displayThreads.isEmpty {
                Spacer()
                VStack(spacing: 9) {
                    Image(systemName: "link").font(.system(size: 23)).foregroundStyle(.secondary)
                    Text(model.taskSource.waitingText).font(.system(size: 13, weight: .medium))
                    Text(model.taskSource == .copilot ? L10n.text("在 GitHub Copilot 中开始本机会话", "Start a local session in GitHub Copilot.") : L10n.text("打开 Codex 后会自动连接", "Open Codex to connect automatically.")).font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
                Spacer()
            } else if model.displayThreads.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Text("🐾").font(.system(size: 26))
                    Text(L10n.text("现在很安静", "All quiet right now")).font(.system(size: 13, weight: .medium))
                    Text(L10n.text("有任务需要你时，我会冒个泡", "A bubble appears when a task needs you.")).font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
                Spacer()
            } else {
                ViewThatFits(in: .vertical) {
                    taskRows.fixedSize(horizontal: false, vertical: true)
                    ScrollView { taskRows }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            Divider().opacity(0.4)
            if model.taskSource == .codex && model.connected && !model.attentionAvailable && model.demo == nil {
                Text(L10n.text("批准提醒可在 Codex CLI 的 /hooks 中启用", "Enable approval alerts with /hooks in Codex CLI.")).font(.system(size: 10)).foregroundStyle(.orange).padding(.horizontal, 14).padding(.top, 8)
            }
            HStack(spacing: 5) {
                Circle().fill(model.connected ? Color.green : Color.gray).frame(width: 5, height: 5)
                Text(model.demo == nil ? (model.connected ? model.taskSource.connectedText : model.connectionText) : L10n.text("示例状态", "Sample status"))
                Spacer()
                if model.runningCount > 0 { Text(L10n.text("\(model.runningCount) 个运行中", "\(model.runningCount) running")) }
            }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 10)
        }
        .foregroundStyle(Color.primary)
        .background {
            RoundedRectangle(cornerRadius: 19)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(Color.black.opacity(0.10), lineWidth: 0.5).allowsHitTesting(false))
        .padding(2)
        .environment(\.colorScheme, .light)
    }

    private var taskRows: some View {
        VStack(spacing: 4) {
            ForEach(model.displayThreads, id: \.taskRowID) { thread in
                Button { if model.demo == nil { model.openThread(thread) } } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: symbol(thread.status))
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(tint(thread.status)).frame(width: 18).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: thread.displayTitle)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
                                .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Text(label(thread.status)).font(.system(size: 10)).foregroundStyle(tint(thread.status))
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.system(size: 9)).foregroundStyle(.tertiary).padding(.top, 4)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.black.opacity(0.07), lineWidth: 0.5)
                        .allowsHitTesting(false))
                }
                .buttonStyle(.plain)
                .help(L10n.text("在 \(model.taskSource.title) 中打开任务", "Open task in \(model.taskSource.title)"))
            }
        }
        .padding(10)
    }

    private func symbol(_ s: CodexActivityStatus) -> String {
        switch s {
        case .awaitingApproval: return "hand.raised.fill"
        case .needsReview: return "exclamationmark.triangle.fill"
        case .awaitingFeedback: return "bubble.left.fill"
        case .awaitingReview: return "checkmark.circle.fill"
        case .running: return "ellipsis.circle"
        case .idle: return "moon"
        }
    }
    private func label(_ s: CodexActivityStatus) -> String {
        switch s {
        case .awaitingApproval: return L10n.text("需要批准", "Needs approval")
        case .needsReview: return L10n.text("任务未完成 · 请查看", "Unfinished · Needs review")
        case .awaitingFeedback: return L10n.text("等你回复", "Waiting for your reply")
        case .awaitingReview: return L10n.text("已完成", "Completed")
        case .running: return L10n.text("正在进行", "In progress")
        case .idle: return L10n.text("空闲", "Idle")
        }
    }
    private func tint(_ s: CodexActivityStatus) -> Color {
        s.requiresAttention ? Color(red: 0.76, green: 0.32, blue: 0.14) : (s == .awaitingReview ? Color(red: 0.18, green: 0.50, blue: 0.35) : .secondary)
    }
}
