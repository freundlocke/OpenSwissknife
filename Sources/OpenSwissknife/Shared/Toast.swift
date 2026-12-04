import AppKit
import Observation
import SwiftUI

/// Result of a drop-field tool, shown as a toast.
struct Outcome: Sendable {
    var title: String
    var detail: String?
    /// New files; clicking the toast shows them in Finder.
    var files: [URL] = []
    /// Text for the clipboard (OCR, QR codes), written on the main thread.
    var clipboard: String?
}

@MainActor
@Observable
final class ToastModel {
    enum Style { case working, done, failed }

    var style: Style = .done
    var title = ""
    var detail: String?
    var files: [URL] = []
    var visible = false
}

/// Small glass capsule at the bottom of the screen: "Working …", then the result.
/// Click it to see new files in Finder.
@MainActor
final class Toast {
    static let shared = Toast()

    private let model = ToastModel()
    private let panel: NSPanel
    private var hideTask: Task<Void, Never>?
    private static let size = NSSize(width: 520, height: 84)

    private init() {
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        let host = ClickThroughHostingView(rootView: ToastView(model: model) { [weak self] in self?.clicked() })
        host.sizingOptions = []
        panel.contentView = host
    }

    func working(_ title: String, detail: String? = nil) {
        present(.working, title, detail, files: [], autoHide: false)
    }

    func done(_ outcome: Outcome) {
        if let text = outcome.clipboard {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        present(.done, outcome.title, outcome.detail, files: outcome.files, autoHide: true)
        Haptics.tap()
    }

    func failed(_ message: String) {
        present(.failed, "That didn't work", message, files: [], autoHide: true)
    }

    private func present(_ style: ToastModel.Style, _ title: String, _ detail: String?, files: [URL], autoHide: Bool) {
        hideTask?.cancel()
        model.style = style
        model.title = title
        model.detail = detail
        model.files = files
        if !panel.isVisible {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: visible.midX - Self.size.width / 2, y: visible.minY + 12))
            }
            panel.orderFrontRegardless()
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { model.visible = true }
        guard autoHide else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(style == .failed ? 4.5 : 3))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    private func dismiss() {
        withAnimation(.easeIn(duration: 0.18)) { model.visible = false }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            self?.panel.orderOut(nil)
        }
    }

    private func clicked() {
        if !model.files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(model.files) }
        dismiss()
    }
}

/// The toast must react to the very first click, without activating the app first.
private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct ToastView: View {
    let model: ToastModel
    let onClick: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title).font(.system(size: 13, weight: .medium))
                if let detail = model.detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if !model.files.isEmpty {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.leading, 4)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 18)
        .frame(height: 48)
        .background(GlassBackground(cornerRadius: 24))
        .foregroundStyle(Theme.text)
        .contentShape(Capsule())
        .onTapGesture(perform: onClick)
        .scaleEffect(model.visible ? 1 : 0.9, anchor: .bottom)
        .offset(y: model.visible ? 0 : 16)
        .opacity(model.visible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 6)
    }

    @ViewBuilder private var icon: some View {
        switch model.style {
        case .working:
            ProgressView().controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 17))
                .foregroundStyle(Color(nsColor: Theme.accent))
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15))
                .foregroundStyle(Theme.alert)
        }
    }
}
