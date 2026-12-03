import AppKit
import SwiftUI

private struct FloatingToastView: View {
    let image: CGImage
    let copied: Bool
    let onOpenEditor: () -> Void
    let onCopy: () -> Void
    let onSave: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "scissors")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 0.0, green: 0.47, blue: 0.84))
                    Text("Snipping Tool")
                        .font(.system(size: 12, weight: .semibold))
                }
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }

            Button(action: onOpenEditor) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(nsImage: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 138)
                        .background(Color.black.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(copied ? "Snip copied to clipboard" : "Snip captured")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.primary)
                        Text("Click here to mark up, crop, or extract text")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Button(action: onOpenEditor) {
                    Label("Mark up", systemImage: "pencil.tip")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color(red: 0.0, green: 0.47, blue: 0.84))
                        )
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)

                Button(action: onCopy) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .frame(width: 30, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Copy")

                Button(action: onSave) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 11))
                        .frame(width: 30, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Save")
            }
        }
        .padding(12)
        .frame(width: 300)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(NSColor.windowBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.32), radius: 18, y: 8)
        )
    }
}

/// Windows 11-style bottom-right floating snip preview toast.
@MainActor
public final class FloatingToastController {
    private var panel: NSPanel?
    private var dismissTimer: Timer?

    public var isVisible: Bool { panel?.isVisible ?? false }

    public init() {}

    public func show(
        image: CGImage,
        copied: Bool,
        onOpenEditor: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onSave: @escaping () -> Void
    ) {
        dismiss()

        let view = FloatingToastView(
            image: image,
            copied: copied,
            onOpenEditor: { [weak self] in
                self?.dismiss()
                onOpenEditor()
            },
            onCopy: {
                onCopy()
            },
            onSave: { [weak self] in
                self?.dismiss()
                onSave()
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )

        let hosting = NSHostingView(rootView: view)
        let size = NSSize(width: 312, height: max(246, hosting.fittingSize.height + 12))
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)

        let frame = NSRect(
            x: visible.maxX - size.width - 18,
            y: visible.minY + 18,
            width: size.width,
            height: size.height
        )

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]
        panel.contentView = hosting
        panel.orderFrontRegardless()
        self.panel = panel

        dismissTimer = Timer.scheduledTimer(withTimeInterval: 6.5, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.dismiss()
            }
        }
    }

    public func dismiss() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
