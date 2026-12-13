import AppKit
import struct SwiftUI.Spring

/// Liquid Glass stepped slider: solid white pill at rest, clear lensed glass while moving.
final class GlassStepSlider: NSView {
    private let onChange: (Int) -> Void
    private let onCommit: (Int) -> Void
    private(set) var selectedIndex: Int { didSet { if selectedIndex != oldValue { onChange(selectedIndex) } } }
    private var committedIndex: Int { didSet { if committedIndex != oldValue { onCommit(committedIndex) } } }

    private let track = NSView()
    private let markers: [NSTextField]
    private let knob = NSGlassEffectView()
    private let knobLabel: NSTextField
    private let knobWidth: CGFloat

    private var position = SpringValue()
    private var lift = SpringValue()
    private var displayLink: CADisplayLink? { didSet { oldValue?.invalidate() } }
    private var lastTimestamp: CFTimeInterval?
    private var dragOffset: CGFloat?

    private static let trackHeight: CGFloat = 28
    private static let knobInset: CGFloat = 2

    init(stops: [String], selected: Int,
         onChange: @escaping (Int) -> Void = { _ in },
         onCommit: @escaping (Int) -> Void) {
        self.selectedIndex = selected
        self.committedIndex = selected
        self.onChange = onChange
        self.onCommit = onCommit

        let knobFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        markers = stops.map { Self.makeLabel($0, font: .systemFont(ofSize: 11, weight: .medium), color: .secondaryLabelColor) }
        knobLabel = Self.makeLabel(stops[selected], font: knobFont, color: .black)
        let widest = stops.map { ($0 as NSString).size(withAttributes: [.font: knobFont]).width }.max() ?? 0
        knobWidth = max(54, ceil(widest) + 26)
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: Self.trackHeight + 12))

        autoresizingMask = [.width]
        wantsLayer = true
        let content = NSView()
        for view in [track, content] {
            view.wantsLayer = true
            view.layer?.cornerCurve = .continuous
        }
        track.layer?.cornerRadius = Self.trackHeight / 2
        track.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        markers.forEach(track.addSubview)
        addSubview(track)

        // Clear glass underneath; fading content's white background drives the glass-to-white transition.
        knob.style = .clear
        content.layer?.masksToBounds = true
        content.addSubview(knobLabel)
        knob.contentView = content
        addSubview(knob)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { displayLink = nil }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        }
    }

    private static func makeLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.alignment = .center
        return label
    }

    override func layout() {
        super.layout()
        track.frame = NSRect(x: 28, y: (bounds.height - Self.trackHeight) / 2,
                             width: bounds.width - 42, height: Self.trackHeight)
        let half = knobWidth / 2 + Self.knobInset
        let span = track.bounds.width - half * 2
        for (i, marker) in markers.enumerated() {
            let x = markers.count > 1 ? half + span * CGFloat(i) / CGFloat(markers.count - 1) : track.bounds.width / 2
            let size = marker.fittingSize
            marker.frame = NSRect(origin: NSPoint(x: x - size.width / 2, y: (Self.trackHeight - size.height) / 2), size: size)
        }
        if displayLink == nil { position.snap(to: markers[selectedIndex].frame.midX) }
        applyAnimationState()
    }

    private func applyAnimationState() {
        guard track.bounds.width > 0 else { return }
        let l = max(0, lift.value)
        let rest = min(max(1 - l, 0), 1)
        let frame = NSRect(x: track.frame.minX + position.value - knobWidth / 2, y: track.frame.minY + Self.knobInset,
                           width: knobWidth, height: Self.trackHeight - Self.knobInset * 2).insetBy(dx: -5 * l, dy: -4 * l)
        let labelHeight = knobLabel.fittingSize.height

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knob.frame = frame
        knob.cornerRadius = frame.height / 2
        knob.contentView?.layer?.cornerRadius = frame.height / 2
        knob.contentView?.layer?.backgroundColor = NSColor.white.withAlphaComponent(rest * rest).cgColor
        knobLabel.frame = NSRect(x: 0, y: (frame.height - labelHeight) / 2, width: frame.width, height: labelHeight)
        knobLabel.alphaValue = rest * rest * rest
        CATransaction.commit()
    }

    private func animate(_ spring: inout SpringValue, to target: CGFloat, response: Double, damping: Double = 1) {
        spring.target = target
        spring.spring = Spring(response: response, dampingRatio: damping)
        guard displayLink == nil, window != nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = min(max(lastTimestamp.map { link.timestamp - $0 } ?? (link.targetTimestamp - link.timestamp), 1 / 240), 1 / 30)
        lastTimestamp = link.timestamp
        position.advance(by: dt)
        lift.advance(by: dt)

        if dragOffset == nil {
            if lift.target > 0, abs(position.value - position.target) < 2.5, abs(position.velocity) < 40 {
                animate(&lift, to: 0, response: 0.42)
                knobLabel.stringValue = markers[selectedIndex].stringValue
            }
            if position.isSettled(0.1), lift.isSettled(0.002) {
                position.snap(to: position.target)
                lift.snap(to: 0)
                displayLink = nil
            }
        }
        applyAnimationState()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if knob.frame.insetBy(dx: -4, dy: -4).contains(point) {
            dragOffset = point.x - knob.frame.midX
            animate(&lift, to: 1, response: 0.22)
        } else if track.frame.insetBy(dx: 0, dy: -6).contains(point) {
            commit(to: nearestStop(to: point.x - track.frame.minX))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragOffset else { return }
        let point = convert(event.locationInWindow, from: nil)
        let x = min(max(point.x - dragOffset - track.frame.minX, markers.first!.frame.midX), markers.last!.frame.midX)
        animate(&position, to: x, response: 0.14)
        selectedIndex = nearestStop(to: x)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragOffset != nil else { return }
        dragOffset = nil
        commit(to: selectedIndex)
    }

    private func commit(to index: Int) {
        animate(&lift, to: 1, response: 0.22)
        animate(&position, to: markers[index].frame.midX, response: 0.55, damping: 0.8)
        selectedIndex = index
        committedIndex = index
    }

    private func nearestStop(to x: CGFloat) -> Int {
        markers.indices.min { abs(markers[$0].frame.midX - x) < abs(markers[$1].frame.midX - x) } ?? selectedIndex
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityValue() -> Any? { markers[selectedIndex].stringValue }
    override func accessibilityPerformIncrement() -> Bool { step(by: 1) }
    override func accessibilityPerformDecrement() -> Bool { step(by: -1) }

    private func step(by delta: Int) -> Bool {
        guard markers.indices.contains(selectedIndex + delta) else { return false }
        commit(to: selectedIndex + delta)
        return true
    }
}

private struct SpringValue {
    var value: CGFloat = 0, velocity: CGFloat = 0, target: CGFloat = 0
    var spring = Spring(response: 0.5, dampingRatio: 0.82)

    mutating func snap(to value: CGFloat) { (self.value, target, velocity) = (value, value, 0) }
    mutating func advance(by dt: TimeInterval) { spring.update(value: &value, velocity: &velocity, target: target, deltaTime: dt) }
    func isSettled(_ epsilon: CGFloat) -> Bool { abs(value - target) < epsilon && abs(velocity) < epsilon * 10 }
}
