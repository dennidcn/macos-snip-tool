import SwiftUI
import AppKit

public struct SnipEditorView: View {
    @ObservedObject var viewModel: SnipEditorViewModel
    @ObservedObject var settings: AppSettings

    let onNewSnip: () -> Void
    let onOpenSettings: () -> Void

    private let windowsBlue = Color(red: 0.0, green: 0.47, blue: 0.84)

    public var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()
            mainContentArea
            if viewModel.baseImage != nil {
                Divider()
                bottomStatusBar
            }
        }
        .frame(minWidth: 780, minHeight: 520)
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Top Windows 11-Style Toolbar

    private var topToolbar: some View {
        HStack(spacing: 8) {
            // Left: + New, Mode, Delay
            Button(action: onNewSnip) {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                    Text("New")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(windowsBlue)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("n", modifiers: .command)
            .help("Start a new snip (⌘N)")

            // Snip mode selector
            Menu {
                ForEach(SnipMode.allCases) { mode in
                    Button {
                        settings.defaultMode = mode
                    } label: {
                        Label(mode.rawValue, systemImage: mode.systemImage)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: settings.defaultMode.systemImage)
                        .font(.system(size: 13))
                    Text(settings.defaultMode.rawValue)
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Snipping mode")

            // Delay selector
            Menu {
                ForEach(SnipDelay.allCases) { delay in
                    Button(delay.label) {
                        settings.defaultDelay = delay
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 12))
                    Text(settings.defaultDelay.shortLabel)
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Capture delay timer")

            if viewModel.baseImage != nil {
                Divider().frame(height: 22).padding(.horizontal, 4)

                // Center: Windows 11 Annotation Tools
                HStack(spacing: 4) {
                    // Ballpoint Pen
                    toolButton(
                        tool: .pen,
                        accentDot: Color(nsColor: viewModel.penColor.nsColor),
                        helpText: "Ballpoint pen (click again for color & size, hold Shift for straight line)"
                    ) {
                        if viewModel.activeTool == .pen {
                            viewModel.showPenPopover.toggle()
                        } else {
                            viewModel.activeTool = .pen
                        }
                    }
                    .popover(isPresented: $viewModel.showPenPopover, arrowEdge: .bottom) {
                        penPopoverContent
                    }

                    // Highlighter
                    toolButton(
                        tool: .highlighter,
                        accentDot: Color(nsColor: viewModel.highlighterColor.nsColor.withAlphaComponent(1.0)),
                        helpText: "Highlighter (click again for color & size)"
                    ) {
                        if viewModel.activeTool == .highlighter {
                            viewModel.showHighlighterPopover.toggle()
                        } else {
                            viewModel.activeTool = .highlighter
                        }
                    }
                    .popover(isPresented: $viewModel.showHighlighterPopover, arrowEdge: .bottom) {
                        highlighterPopoverContent
                    }

                    // Shapes
                    toolButton(
                        tool: .shape,
                        customIcon: viewModel.shapeKind.systemImage,
                        accentDot: Color(nsColor: viewModel.shapeColor.nsColor),
                        helpText: "Shapes — Rectangle, Ellipse, Line, Arrow (click again to configure)"
                    ) {
                        if viewModel.activeTool == .shape {
                            viewModel.showShapePopover.toggle()
                        } else {
                            viewModel.activeTool = .shape
                        }
                    }
                    .popover(isPresented: $viewModel.showShapePopover, arrowEdge: .bottom) {
                        shapePopoverContent
                    }

                    // Eraser
                    toolButton(
                        tool: .eraser,
                        helpText: "Stroke eraser (click again for Erase all ink)"
                    ) {
                        if viewModel.activeTool == .eraser {
                            viewModel.showEraserPopover.toggle()
                        } else {
                            viewModel.activeTool = .eraser
                        }
                    }
                    .popover(isPresented: $viewModel.showEraserPopover, arrowEdge: .bottom) {
                        eraserPopoverContent
                    }

                    Divider().frame(height: 18).padding(.horizontal, 4)

                    // Crop
                    toolButton(tool: .crop, helpText: "Image crop") {
                        viewModel.activeTool = (viewModel.activeTool == .crop) ? .pen : .crop
                    }

                    // Text Actions (OCR)
                    toolButton(tool: .textActions, helpText: "Text actions — Copy or redact text (OCR)") {
                        viewModel.activeTool = (viewModel.activeTool == .textActions) ? .pen : .textActions
                    }

                    Divider().frame(height: 18).padding(.horizontal, 4)

                    // Undo / Redo
                    iconActionButton(systemImage: "arrow.uturn.backward", disabled: !viewModel.canUndo, help: "Undo (⌘Z)") {
                        viewModel.undo()
                    }
                    .keyboardShortcut("z", modifiers: .command)

                    iconActionButton(systemImage: "arrow.uturn.forward", disabled: !viewModel.canRedo, help: "Redo (⌘⇧Z)") {
                        viewModel.redo()
                    }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                }
            }

            Spacer()

            // Right: Copy, Save, Share, Settings
            if viewModel.baseImage != nil {
                Button {
                    viewModel.copyToClipboard()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                        Text("Copy")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
                }
                .buttonStyle(.plain)
                .keyboardShortcut("c", modifiers: .command)
                .help("Copy annotated snip to clipboard (⌘C)")

                iconActionButton(systemImage: "square.and.arrow.down", help: "Save as… (⌘S)") {
                    viewModel.saveWithPanel()
                }
                .keyboardShortcut("s", modifiers: .command)

                SharePickerButton(imageProvider: { viewModel.renderedImage() })
                    .frame(width: 28, height: 28)
                    .help("Share snip")
            }

            iconActionButton(systemImage: "gearshape", help: "Settings") {
                onOpenSettings()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func toolButton(
        tool: EditorTool,
        customIcon: String? = nil,
        accentDot: Color? = nil,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        let isSelected = viewModel.activeTool == tool
        return Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: customIcon ?? tool.systemImage)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                if let dot = accentDot {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(dot)
                        .frame(width: 14, height: 3)
                } else {
                    Spacer().frame(height: 3)
                }
            }
            .foregroundColor(isSelected ? windowsBlue : .primary)
            .frame(width: 32, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? windowsBlue.opacity(0.14) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(isSelected ? windowsBlue.opacity(0.45) : Color.clear, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private func iconActionButton(
        systemImage: String,
        disabled: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundColor(disabled ? .secondary.opacity(0.4) : .primary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(disabled ? 0.0 : 0.04))
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    // MARK: - Tool Popovers

    private var penPopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ballpoint pen")
                .font(.system(size: 13, weight: .semibold))

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 4), spacing: 8) {
                ForEach(RGBA.penPalette, id: \.self) { swatch in
                    Circle()
                        .fill(Color(nsColor: swatch.nsColor))
                        .frame(width: 22, height: 22)
                        .overlay(
                            Circle()
                                .stroke(viewModel.penColor == swatch ? windowsBlue : Color.primary.opacity(0.25),
                                        lineWidth: viewModel.penColor == swatch ? 2.5 : 1)
                        )
                        .onTapGesture {
                            viewModel.penColor = swatch
                        }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Size")
                        .font(.system(size: 12))
                    Spacer()
                    Text("\(Int(viewModel.penWidth)) px")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Slider(value: $viewModel.penWidth, in: 1...24, step: 1)
            }
        }
        .padding(14)
        .frame(width: 190)
    }

    private var highlighterPopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Highlighter")
                .font(.system(size: 13, weight: .semibold))

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 3), spacing: 8) {
                ForEach(RGBA.highlighterPalette, id: \.self) { swatch in
                    Circle()
                        .fill(Color(nsColor: swatch.nsColor.withAlphaComponent(0.9)))
                        .frame(width: 24, height: 24)
                        .overlay(
                            Circle()
                                .stroke(viewModel.highlighterColor == swatch ? windowsBlue : Color.primary.opacity(0.2),
                                        lineWidth: viewModel.highlighterColor == swatch ? 2.5 : 1)
                        )
                        .onTapGesture {
                            viewModel.highlighterColor = swatch
                        }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Thickness")
                        .font(.system(size: 12))
                    Spacer()
                    Text("\(Int(viewModel.highlighterWidth)) px")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Slider(value: $viewModel.highlighterWidth, in: 10...48, step: 2)
            }
        }
        .padding(14)
        .frame(width: 190)
    }

    private var shapePopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Shapes")
                .font(.system(size: 13, weight: .semibold))

            HStack(spacing: 6) {
                ForEach(ShapeKind.allCases) { kind in
                    Button {
                        viewModel.shapeKind = kind
                    } label: {
                        Image(systemName: kind.systemImage)
                            .font(.system(size: 14))
                            .frame(width: 34, height: 30)
                            .foregroundColor(viewModel.shapeKind == kind ? .white : .primary)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(viewModel.shapeKind == kind ? windowsBlue : Color.primary.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                    .help(kind.rawValue)
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 4), spacing: 8) {
                ForEach(RGBA.penPalette, id: \.self) { swatch in
                    Circle()
                        .fill(Color(nsColor: swatch.nsColor))
                        .frame(width: 22, height: 22)
                        .overlay(
                            Circle()
                                .stroke(viewModel.shapeColor == swatch ? windowsBlue : Color.primary.opacity(0.25),
                                        lineWidth: viewModel.shapeColor == swatch ? 2.5 : 1)
                        )
                        .onTapGesture {
                            viewModel.shapeColor = swatch
                        }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Stroke")
                        .font(.system(size: 12))
                    Spacer()
                    Text("\(Int(viewModel.shapeWidth)) px")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Slider(value: $viewModel.shapeWidth, in: 1...18, step: 1)
            }

            if viewModel.shapeKind == .rectangle || viewModel.shapeKind == .ellipse {
                Toggle("Tinted fill", isOn: $viewModel.shapeFilled)
                    .font(.system(size: 12))
            }
        }
        .padding(14)
        .frame(width: 205)
    }

    private var eraserPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Eraser")
                .font(.system(size: 13, weight: .semibold))
            Text("Click or drag across any stroke, shape, or redaction to remove it.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Divider()
            Button(role: .destructive) {
                viewModel.eraseAllInk()
                viewModel.showEraserPopover = false
            } label: {
                Label("Erase all ink", systemImage: "trash")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(viewModel.annotations.isEmpty)
        }
        .padding(14)
        .frame(width: 200)
    }

    // MARK: - Main Content Area

    @ViewBuilder
    private var mainContentArea: some View {
        if let img = viewModel.baseImage {
            ZStack(alignment: .top) {
                GeometryReader { geo in
                    let baseSize = computeCanvasSize(image: img, container: geo.size)
                    ScrollView([.horizontal, .vertical]) {
                        ZStack {
                            AnnotationCanvasRepresentable(viewModel: viewModel, displaySize: baseSize)
                                .frame(width: baseSize.width, height: baseSize.height)
                                .shadow(color: .black.opacity(0.28), radius: 14, y: 4)
                                .padding(28)
                        }
                        .frame(
                            minWidth: geo.size.width,
                            minHeight: geo.size.height,
                            alignment: .center
                        )
                    }
                    .background(Color(NSColor.underPageBackgroundColor))
                }

                // Contextual floating bar for Crop or Text Actions (OCR)
                if viewModel.activeTool == .crop {
                    cropActionBar
                        .padding(.top, 12)
                } else if viewModel.activeTool == .textActions {
                    ocrActionBar
                        .padding(.top, 12)
                }

                // Transient status banner
                if let status = viewModel.statusBanner {
                    VStack {
                        Spacer()
                        Text(status)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                Capsule()
                                    .fill(Color.black.opacity(0.82))
                            )
                            .padding(.bottom, 14)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
        } else {
            emptyLauncherState
        }
    }

    private var cropActionBar: some View {
        HStack(spacing: 10) {
            if let r = viewModel.cropRect {
                Text("\(Int(r.width.rounded())) × \(Int(r.height.rounded())) px")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundColor(.white)
            }
            Divider().frame(height: 16).background(Color.white.opacity(0.25))
            Button {
                viewModel.applyCrop()
            } label: {
                Label("Apply", systemImage: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(windowsBlue))
            }
            .buttonStyle(.plain)

            Button {
                viewModel.cancelCrop()
            } label: {
                Label("Cancel", systemImage: "xmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.13, green: 0.14, blue: 0.17).opacity(0.94))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        )
    }

    private var ocrActionBar: some View {
        HStack(spacing: 10) {
            if viewModel.isScanningOCR {
                ProgressView()
                    .scaleEffect(0.65)
                    .frame(width: 16, height: 16)
                Text("Scanning text…")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
            } else {
                Button {
                    viewModel.copyAllOCRText()
                } label: {
                    Label("Copy all text", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(windowsBlue))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.recognizedBlocks.isEmpty)

                Button {
                    viewModel.quickRedactSensitiveText()
                } label: {
                    Label("Quick redact", systemImage: "eye.slash.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
                .help("Automatically redact detected email addresses and phone numbers")

                Divider().frame(height: 16).background(Color.white.opacity(0.25))

                Text("Click text:")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))

                Picker("", selection: $viewModel.ocrClickAction) {
                    Text("Copy").tag(OCRClickAction.copy)
                    Text("Redact").tag(OCRClickAction.redact)
                }
                .pickerStyle(.segmented)
                .frame(width: 126)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.13, green: 0.14, blue: 0.17).opacity(0.94))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        )
    }

    private var emptyLauncherState: some View {
        VStack(spacing: 20) {
            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(windowsBlue.opacity(0.12))
                    .frame(width: 78, height: 78)
                Image(systemName: "scissors")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundColor(windowsBlue)
            }

            VStack(spacing: 6) {
                Text("Snipping Tool")
                    .font(.system(size: 22, weight: .semibold))
                Text("Click **New** or press **\(HotkeyFormatter.displayString(for: settings.hotkey))** anywhere to capture your screen.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                ForEach(SnipMode.allCases) { mode in
                    Button {
                        settings.defaultMode = mode
                        onNewSnip()
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: mode.systemImage)
                                .font(.system(size: 18))
                                .foregroundColor(settings.defaultMode == mode ? windowsBlue : .primary)
                            Text(mode.rawValue)
                                .font(.system(size: 12, weight: .medium))
                        }
                        .frame(width: 104, height: 66)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(NSColor.controlBackgroundColor))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(settings.defaultMode == mode ? windowsBlue : Color.primary.opacity(0.12), lineWidth: 1.2)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if let error = viewModel.errorMessage {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(error)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open System Settings") {
                        ScreenCaptureEngine.shared.openScreenRecordingPreferences()
                    }
                    .controlSize(.small)
                }
                .padding(12)
                .frame(maxWidth: 560)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                        )
                )
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: - Bottom Status Bar

    private var bottomStatusBar: some View {
        HStack(spacing: 12) {
            if let img = viewModel.baseImage {
                Text("\(img.width) × \(img.height) px")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            Text(toolHintText)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)

            Spacer()

            HStack(spacing: 6) {
                Button {
                    viewModel.zoomOut()
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .help("Zoom out")

                Button {
                    if viewModel.fitToWindow {
                        viewModel.zoomToActualSize()
                    } else {
                        viewModel.resetZoomToFit()
                    }
                } label: {
                    Text(viewModel.fitToWindow ? "Fit" : "\(Int((viewModel.zoomScale * 100).rounded()))%")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .frame(minWidth: 42)
                }
                .buttonStyle(.plain)
                .help("Toggle Fit to Window / 100%")

                Button {
                    viewModel.zoomIn()
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .help("Zoom in")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(NSColor.controlBackgroundColor))
    }

    private var toolHintText: String {
        switch viewModel.activeTool {
        case .select: return "Pointer"
        case .pen: return "Ballpoint pen — Hold Shift while dragging for a straight line"
        case .highlighter: return "Highlighter — Hold Shift for straight highlight"
        case .shape: return "\(viewModel.shapeKind.rawValue) — Hold Shift to constrain proportions"
        case .eraser: return "Eraser — Click or drag over strokes to erase"
        case .crop: return "Drag corners or edges to crop, then click Apply"
        case .textActions: return "Click any highlighted text block to \(viewModel.ocrClickAction == .copy ? "copy" : "redact") it"
        }
    }

    private func computeCanvasSize(image: CGImage, container: CGSize) -> CGSize {
        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        guard imgW > 0, imgH > 0 else { return .zero }

        let backingScale = NSScreen.main?.backingScaleFactor ?? 2.0
        let logicalW = imgW / backingScale
        let logicalH = imgH / backingScale

        if viewModel.fitToWindow {
            let availW = max(120, container.width - 64)
            let availH = max(120, container.height - 64)
            let fitScale = min(1.0, min(availW / logicalW, availH / logicalH))
            return CGSize(width: logicalW * fitScale, height: logicalH * fitScale)
        } else {
            return CGSize(width: logicalW * viewModel.zoomScale, height: logicalH * viewModel.zoomScale)
        }
    }
}

/// Native macOS Share Sheet button wrapping NSSharingServicePicker.
private struct SharePickerButton: NSViewRepresentable {
    let imageProvider: () -> CGImage?

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Share")!, target: context.coordinator, action: #selector(Coordinator.shareClicked(_:)))
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.imagePosition = .imageOnly
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.imageProvider = imageProvider
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(imageProvider: imageProvider)
    }

    final class Coordinator: NSObject {
        var imageProvider: () -> CGImage?
        init(imageProvider: @escaping () -> CGImage?) { self.imageProvider = imageProvider }

        @objc func shareClicked(_ sender: NSButton) {
            guard let cg = imageProvider() else { return }
            let nsImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            let picker = NSSharingServicePicker(items: [nsImage])
            picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }
    }
}
