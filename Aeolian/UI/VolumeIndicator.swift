import SwiftUI

/// Shows the new volume under the menu bar and lets the user drag it, like the one macOS shows
/// for its own volume keys.
@MainActor
final class VolumeIndicator {
    private let output: OutputDeviceService
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?
    /// The pointer is over the indicator, so it must not disappear.
    private var isHeld = false

    init(output: OutputDeviceService) {
        self.output = output
    }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        if let size = panel.contentView?.fittingSize { panel.setContentSize(size) }
        if !panel.isVisible { place(panel) }
        panel.alphaValue = 1
        // Unlike the usual way to show a window, this does not take the keyboard from the current app.
        panel.orderFrontRegardless()
        hideSoon()
    }

    func hide() {
        hiding?.cancel()
        panel?.orderOut(nil)
    }

    private func hideSoon() {
        hiding?.cancel()
        guard !isHeld else { return }
        hiding = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let panel else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }

    /// Exactly where macOS shows its own one: under its sound icon. If that icon is hidden, under
    /// ours, and if there is none either, in the corner.
    private func place(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let area = screen.visibleFrame
        let ourIcon = NSApp.windows.first {
            $0.level == .statusBar && $0.frame.height < 60 && screen.frame.intersects($0.frame)
        }
        let size = panel.frame.size
        let wanted = (Self.soundIconCenter(on: screen) ?? ourIcon?.frame.midX).map { $0 - size.width / 2 } ?? .infinity
        let x = min(max(wanted, area.minX + 12), area.maxX - size.width - 12)
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: area.maxY - 10 + VolumeIndicatorView.margin))
    }

    /// Read through Accessibility. The user has already allowed it: without it we do not get the keys.
    private static func soundIconCenter(on screen: NSScreen) -> CGFloat? {
        guard let controlCenter = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.controlcenter").first else { return nil }
        func read(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
        }
        let app = AXUIElementCreateApplication(controlCenter.processIdentifier)
        // If Control Center is busy, a key press must not wait for it.
        AXUIElementSetMessagingTimeout(app, 0.1)
        guard let bar = read(app, kAXExtrasMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let icons = read(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
              let icon = icons.first(where: {
                  read($0, kAXIdentifierAttribute) as? String == "com.apple.menuextra.sound"
              }),
              let position = read(icon, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = read(icon, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              // Hidden icons stay in the list, but without a size.
              extent.width > 0 else { return nil }
        let center = origin.x + extent.width / 2
        return (screen.frame.minX...screen.frame.maxX).contains(center) ? center : nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = ClickableHostingView(rootView: VolumeIndicatorView(output: output, onHover: { [weak self] isInside in
            guard let self else { return }
            isHeld = isInside
            if isInside {
                hiding?.cancel()
                self.panel?.alphaValue = 1
            } else {
                hideSoon()
            }
        }, onClose: { [weak self] in
            self?.isHeld = false
            self?.hide()
        }))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The glass has its own shadow, and the one of the window draws a black line around it.
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        // Also above full-screen videos and on every desktop.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }
}

/// Normally the first click in a background window only brings it to the front.
private final class ClickableHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct VolumeIndicatorView: View {
    let output: OutputDeviceService
    var onHover: (Bool) -> Void = { _ in }
    var onClose: () -> Void = {}
    @State var isHovered = false

    static let margin: CGFloat = 4

    var body: some View {
        // The sizes and colours are measured on a screenshot of the macOS indicator.
        VStack(alignment: .leading, spacing: 6) {
            Text(output.currentDevice?.name ?? "")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .lineLimit(1)
            HStack(spacing: 0) {
                Image(systemName: output.isSilent ? "speaker.slash.fill" : "speaker.fill")
                    .frame(width: 14.5, alignment: .leading)
                    .offset(x: -2.5)
                WhiteSlider(
                    value: output.isMuted == true ? 0 : output.volume ?? 1,
                    isHovered: isHovered,
                    onChange: output.moveSlider,
                    onHeld: output.sliderHeld)
                    .frame(width: 222)
                Image(systemName: "speaker.wave.3.fill")
                    .padding(.leading, 4.5)
            }
        }
        .foregroundStyle(Color.primary)
        .padding(.leading, 16)
        .padding(.bottom, 3)
        .frame(width: 292, height: 64, alignment: .leading)
        .modifier(GlassBackground())
        .overlay(alignment: .topLeading) {
            if isHovered {
                Button("Close", systemImage: "xmark", action: onClose)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .background(.regularMaterial, in: .circle)
                    .contentShape(.circle)
                    .offset(x: -2, y: -2)
            }
        }
        // Room for the button, which sticks out of the corner.
        .padding(Self.margin)
        .onHover {
            isHovered = $0
            onHover($0)
        }
    }
}

/// The indicator's window is never the active one, and macOS draws its own slider grey there.
private struct WhiteSlider: View {
    let value: Float
    /// As in macOS: the knob is there only for the pointer, otherwise there are marks for the 16 steps of the keys.
    let isHovered: Bool
    let onChange: (Float) -> Void
    let onHeld: (Bool) -> Void
    @State private var isDragging = false
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    private static let knob = CGSize(width: 18, height: 14)
    private static let marksInset: CGFloat = 5.2

    var body: some View {
        GeometryReader { geometry in
            let path = geometry.size.width - Self.knob.width
            let position = path * CGFloat(value)
            let marks = geometry.size.width - 2 * Self.marksInset
            let hasKnob = isHovered || isDragging
            let filled = hasKnob ? position + Self.knob.width / 2 : value == 0 ? 0 : Self.marksInset + marks * CGFloat(value)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(nsColor: .labelColor).opacity(0.1)).frame(height: 4)
                Capsule().fill(isDark ? .white : Color(nsColor: .labelColor)).frame(width: filled, height: 4)
                Capsule().fill(Color(white: isDark ? 0.88 : 1)).shadow(color: .black.opacity(0.3), radius: 1)
                    .frame(width: Self.knob.width, height: Self.knob.height)
                    .offset(x: position)
                    .opacity(hasKnob ? 1 : 0)
                ForEach(0...16, id: \.self) { step in
                    Circle().fill(Color(nsColor: .labelColor).opacity(0.12)).frame(width: 2, height: 2)
                        .offset(x: Self.marksInset - 1 + marks * CGFloat(step) / 16, y: 6)
                }
                .opacity(hasKnob ? 0 : 1)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !isDragging {
                        isDragging = true
                        onHeld(true)
                    }
                    onChange(Float(min(max((drag.location.x - Self.knob.width / 2) / path, 0), 1)))
                }
                .onEnded { _ in
                    isDragging = false
                    onHeld(false)
                })
        }
        .frame(height: 16)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { onChange($0) }), in: 0...1) { Text("Main volume") }
        }
    }
}

/// The material of macOS 26, and the closest thing on earlier versions.
private struct GlassBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    private let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
    /// In the dark theme the glass of macOS's own indicator is lighter than the one apps get,
    /// and its edge shines at the top and the bottom.
    private static let rim = LinearGradient(
        colors: [.white.opacity(0.38), .white.opacity(0.08), .white.opacity(0.38)], startPoint: .top, endPoint: .bottom)

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content
                .background { if colorScheme == .dark { shape.fill(.white.opacity(0.09)) } }
                .overlay { if colorScheme == .dark { shape.strokeBorder(Self.rim, lineWidth: 0.5) } }
                .glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}
