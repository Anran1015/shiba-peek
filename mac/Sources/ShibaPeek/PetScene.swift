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
                } else if model.pose == .full && model.napFrame > 0 {
                    Image(decorative: HeadArtwork.napSprite(coat: model.coat, frame: model.napFrame, mirrored: model.walkMirrored).cgImage!, scale: 3)
                        .interpolation(.high).resizable()
                        .overlay { if model.napFrame == 8 { SleepLetters(still: model.reduceMotion, mirrored: model.walkMirrored, started: model.napSince) } }
                } else {
                    ShibaArt(pose: model.pose, coat: model.coat, wag: !model.reduceMotion, blink: model.blink, gaze: model.gaze)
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
                .accessibilityLabel(model.coat.title + "，" + model.statusLabel)
                .accessibilityAction(named: Text("桌宠设置")) { model.window?.showPetMenu() }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.tap() }
                .accessibilityActions {
                    if model.taskStatusEnabled { Button("查看任务") { model.openTasks() } }
                }
                .accessibilityAction(named: Text("回到屏幕边缘")) { model.dock() }
                .position(x: model.petRect.midX, y: model.size.height - model.petRect.midY)
                .help(model.statusLabel + (" · " + model.faceAction))

            if model.mood != .idle {
                StatusBubble(mood: model.mood, number: model.badgeNumber)
                    .frame(width: model.badgeRect.width, height: model.badgeRect.height)
                    .onTapGesture { model.openTasks() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.openTasks() }
                    .help("查看任务")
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

private struct SleepLetters: View {
    var still: Bool
    var mirrored: Bool
    var started: TimeInterval

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: still)) { _ in
            Canvas { context, size in
                for i in 0..<3 {
                    let elapsed = (ProcessInfo.processInfo.systemUptime - started) - Double(i) * 0.89
                    let phase = still ? (i == 0 ? 0.5 : -1) : elapsed.truncatingRemainder(dividingBy: 3.76) / 2.5
                    guard phase >= 0, phase < 1 else { continue }
                    var layer = context
                    layer.opacity = min(1, min(phase / 0.18, (1 - phase) / 0.28)) * 0.78
                    layer.translateBy(x: size.width * (141 + 42 * phase) / 330, y: size.height * (61 - 48 * phase) / 189)
                    if mirrored { layer.scaleBy(x: -1, y: 1) }
                    layer.draw(Text("z").font(.system(size: size.height * (0.055 + 0.025 * phase), weight: .semibold, design: .rounded)).foregroundColor(.secondary), at: .zero)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct StatusBubble: View {
    let mood: PetMood
    var number = 0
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
                        .font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                case .working:
                    HStack(spacing: 2) { ForEach(0..<3) { _ in Circle().fill(Color(red: 0.67, green: 0.43, blue: 0.25)).frame(width: 2.5, height: 2.5) } }
                case .disconnected:
                    Image(systemName: "wifi.slash").font(.system(size: 9)).foregroundStyle(.secondary)
                case .idle: EmptyView()
                }
            }
            .transaction { $0.animation = nil }
            .frame(maxWidth: .infinity)
            .frame(height: mood == .complete ? 27 : 16)
            .background(bubbleColor, in: RoundedRectangle(cornerRadius: 7))
            BubbleTail().fill(bubbleColor).frame(width: 6, height: 4)
        }
        .shadow(color: .black.opacity(0.10), radius: 4, y: 2)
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
                Text("Codex").font(.system(size: 14, weight: .semibold))
                Spacer()
                Image(systemName: "minus")
                    .frame(width: 32, height: 28)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .overlay { CollapseControl(onPress: model.closeTasks) }
            }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
            Divider().opacity(0.4)
            if model.demo != nil {
                Text("演示模式").font(.system(size: 11, weight: .medium)).foregroundStyle(.orange).padding(.horizontal, 16).padding(.top, 8)
            }
            if !model.connected && model.demo == nil {
                Spacer()
                VStack(spacing: 9) {
                    Image(systemName: "link").font(.system(size: 23)).foregroundStyle(.secondary)
                    Text("等待连接 Codex").font(.system(size: 13, weight: .medium))
                    Text("打开 Codex 后会自动连接").font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
                Spacer()
            } else if model.displayThreads.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Text("🐾").font(.system(size: 26))
                    Text("现在很安静").font(.system(size: 13, weight: .medium))
                    Text("有任务需要你时，我会冒个泡").font(.system(size: 11)).foregroundStyle(.secondary)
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
            if model.connected && !model.attentionAvailable && model.demo == nil {
                Text("批准提醒可在 Codex CLI 的 /hooks 中启用").font(.system(size: 10)).foregroundStyle(.orange).padding(.horizontal, 14).padding(.top, 8)
            }
            HStack(spacing: 5) {
                Circle().fill(model.connected ? Color.green : Color.gray).frame(width: 5, height: 5)
                Text(model.demo == nil ? (model.connected ? "已连接 Codex" : model.connectionText) : "示例状态")
                Spacer()
                if model.runningCount > 0 { Text("\(model.runningCount) 个运行中") }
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
            ForEach(model.displayThreads) { thread in
                Button { if model.demo == nil { model.openThread(thread) } } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: symbol(thread.status))
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(tint(thread.status)).frame(width: 18).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: thread.title)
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
                .help("在 Codex 中打开任务")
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
        case .awaitingApproval: return "需要批准"
        case .needsReview: return "任务未完成 · 请查看"
        case .awaitingFeedback: return "等你回复"
        case .awaitingReview: return "已完成 · 待查看"
        case .running: return "正在进行"
        case .idle: return "空闲"
        }
    }
    private func tint(_ s: CodexActivityStatus) -> Color {
        s.requiresAttention ? Color(red: 0.76, green: 0.32, blue: 0.14) : (s == .awaitingReview ? Color(red: 0.18, green: 0.50, blue: 0.35) : .secondary)
    }
}
