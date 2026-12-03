import AppKit
import SwiftUI

@MainActor
private final class CountdownState: ObservableObject {
    @Published var secondsRemaining: Int
    init(seconds: Int) { self.secondsRemaining = seconds }
}

private struct CountdownHUDView: View {
    @ObservedObject var state: CountdownState
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "timer")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Color(red: 0.25, green: 0.67, blue: 1.0))

            Text("Snipping in \(state.secondsRemaining)…")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .monospacedDigit()

            Button("Cancel", action: onCancel)
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        )
    }
}

/// Floating countdown HUD for 3s / 5s / 10s delayed snips.
@MainActor
public final class DelayCountdownHUD {
    private var panel: NSPanel?
    private var timer: Timer?
    private var state: CountdownState?
    private var onCancel: (() -> Void)?

    public init() {}

    public func start(seconds: Int, onFire: @escaping () -> Void, onCancel: @escaping () -> Void) {
        cancelSilent()
        self.onCancel = onCancel
        let hudState = CountdownState(seconds: seconds)
        self.state = hudState

        let view = CountdownHUDView(state: hudState) { [weak self] in
            self?.cancel()
        }
        let hosting = NSHostingView(rootView: view)
        let size = NSSize(width: max(230, hosting.fittingSize.width), height: max(44, hosting.fittingSize.height))
        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)

        let frame = NSRect(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.maxY - size.height - 28,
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

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let hudState = self.state else { return }
                if hudState.secondsRemaining > 1 {
                    hudState.secondsRemaining -= 1
                } else {
                    self.cancelSilent()
                    if !ScreenCaptureEngine.shared.hasCachedOwnAppExclusion {
                        try? await Task.sleep(nanoseconds: 20_000_000)
                    }
                    onFire()
                }
            }
        }
    }

    public func cancel() {
        let cb = onCancel
        cancelSilent()
        cb?()
    }

    public func cancelSilent() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        state = nil
        onCancel = nil
    }
}
