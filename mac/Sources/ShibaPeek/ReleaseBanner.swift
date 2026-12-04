import AppKit
import SwiftUI

/// A nonactivating notice leaves the app the user is typing in focused.
@MainActor
final class ReleaseBanner {
    private var panel: NSPanel?
    private var timeout: Timer?

    func show(_ release: PetRelease, open: @escaping (URL) -> Void) -> Bool {
        guard let screen = NSScreen.main else { return false }
        dismiss()
        let view = HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Shiba Peek").font(.headline)
                Text("新版 " + release.tag + " 已发布")
            }
            Button("查看下载页") { [weak self] in self?.dismiss(); open(release.page) }
            Button { [weak self] in self?.dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).accessibilityLabel("关闭提醒")
        }.padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        let host = NSHostingView(rootView: view)
        let frame = screen.visibleFrame
        let size = host.fittingSize
        let rect = NSRect(x: frame.maxX - size.width - 14, y: frame.maxY - size.height - 14,
                          width: size.width, height: size.height)
        let notice = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        notice.contentView = host
        notice.isReleasedWhenClosed = false
        notice.backgroundColor = .clear
        notice.isOpaque = false
        notice.hasShadow = true
        notice.hidesOnDeactivate = false
        notice.level = .floating
        notice.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel = notice
        notice.orderFrontRegardless()
        timeout = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
        return notice.isVisible
    }

    func dismiss() {
        timeout?.invalidate()
        timeout = nil
        panel?.close()
        panel = nil
    }
}
