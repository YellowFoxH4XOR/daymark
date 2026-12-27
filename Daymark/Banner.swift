import AppKit
import SwiftUI

/// A short message floating over every app, for things that happen while Daymark's window is out of sight.
@MainActor
final class Banner {
    static let shared = Banner()
    private var dismissal: Task<Void, Never>?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }()

    func show(_ title: String, detail: String, icon: NSImage? = nil) {
        let content = NSHostingView(rootView: BannerView(title: title, detail: detail, icon: icon ?? NSApp.applicationIconImage))
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.maxY - panel.frame.height - 60))
        }
        panel.orderFrontRegardless()
        dismissal?.cancel()
        dismissal = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }
}

private struct BannerView: View {
    let title: String
    let detail: String
    let icon: NSImage?

    var body: some View {
        HStack(spacing: 13) {
            if let icon { Image(nsImage: icon).resizable().frame(width: 40, height: 40) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(Color.muted).monospacedDigit()
            }
        }
        .foregroundStyle(Color.ink).padding(18)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.rule))
        .fixedSize()
    }
}
