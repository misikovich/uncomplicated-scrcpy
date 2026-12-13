import AppKit

/// A Liquid Glass stepped picker in the style of the macOS 27 audio menu:
///
///     (  Low      [ Medium ]      Native  )
///
/// A capsule track with a faint label at each stop and a pill-shaped glass knob.
/// At rest the knob is a solid white pill. Whenever it moves (a click on the
/// track, or a drag) it lifts into clear glass that lenses the track beneath,
/// travels on a spring, and only turns white again once it has settled.
final class GlassStepSlider: NSView {
    private let stops: [String]
    private let onChange: (Int) -> Void  // live, while dragging
    private let onCommit: (Int) -> Void  // once, when the knob is released

    private(set) var selectedIndex: Int
    private var committedIndex: Int

    // Views
    private let track = NSView()
    private var markers: [NSTextField] = []
    private let knob = NSGlassEffectView()
    private let knobFill = NSView()      // white "resting" layer that fades out while moving
    private let knobLabel = NSTextField(labelWithString: "")

    // Animation state
    private var position = Spring(value: 0, target: 0, response: 0.5, damping: 0.82)
    private var lift = Spring(value: 0, target: 0, response: 0.28, damping: 1)
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var hasPlacedKnob = false
    /// Mouse is down on the knob: it stays lifted until released.
    private var holding = false
    private var dragOffset: CGFloat?

    private static let trackHeight: CGFloat = 28
    private static let knobInset: CGFloat = 2
    private static let leading: CGFloat = 28
    private static let trailing: CGFloat = 14

    // Spring tunings: eased, unhurried travel with only a hint of overshoot.
    private static let travel = (response: 0.55, damping: 0.8)
    private static let follow = (response: 0.14, damping: 1.0)   // tracking the cursor
    private static let liftUp = (response: 0.22, damping: 1.0)
    private static let settleDown = (response: 0.42, damping: 1.0)

    init(stops: [String], selected: Int,
         onChange: @escaping (Int) -> Void = { _ in },
         onCommit: @escaping (Int) -> Void) {
        self.stops = stops
        self.selectedIndex = selected
        self.committedIndex = selected
        self.onChange = onChange
        self.onCommit = onCommit
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: Self.trackHeight + 12))
        autoresizingMask = [.width]
        wantsLayer = true

        track.wantsLayer = true
        track.layer?.cornerCurve = .continuous
        addSubview(track)

        for stop in stops {
            let marker = NSTextField(labelWithString: stop)
            marker.font = .systemFont(ofSize: 11, weight: .medium)
            marker.textColor = .secondaryLabelColor
            marker.alignment = .center
            marker.sizeToFit()
            track.addSubview(marker)
            markers.append(marker)
        }

        // The knob is always clear glass; the white fill on top of it is what
        // fades, so the glass-to-white transition can be animated continuously.
        knob.style = .clear
        let content = NSView()
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        content.layer?.cornerCurve = .continuous
        knobFill.wantsLayer = true
        knobFill.autoresizingMask = [.width, .height]
        content.addSubview(knobFill)
        knobLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        knobLabel.textColor = .black
        knobLabel.alignment = .center
        knobLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(knobLabel)
        NSLayoutConstraint.activate([
            knobLabel.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            knobLabel.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        knob.contentView = content
        addSubview(knob)

        knobLabel.stringValue = stops[selected]
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityValue(stops[selected])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { stopDisplayLink() }
    }

    // MARK: Geometry

    private var knobWidth: CGFloat {
        // Wide enough for the longest stop label, like a pill-shaped button.
        let font = knobLabel.font ?? .systemFont(ofSize: 12)
        let widest = stops.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return max(54, ceil(widest) + 26)
    }

    /// Centre x of the knob for each stop, inside the track's coordinate space.
    private var stopCenters: [CGFloat] {
        let width = track.bounds.width
        let half = knobWidth / 2 + Self.knobInset
        guard stops.count > 1 else { return [width / 2] }
        let span = width - half * 2
        return stops.indices.map { half + span * CGFloat($0) / CGFloat(stops.count - 1) }
    }

    override func layout() {
        super.layout()
        track.frame = NSRect(x: Self.leading, y: (bounds.height - Self.trackHeight) / 2,
                             width: bounds.width - Self.leading - Self.trailing, height: Self.trackHeight)
        track.layer?.cornerRadius = Self.trackHeight / 2
        let centers = stopCenters
        for (marker, x) in zip(markers, centers) {
            let size = marker.fittingSize
            marker.frame = NSRect(x: x - size.width / 2, y: (Self.trackHeight - size.height) / 2,
                                  width: size.width, height: size.height)
        }
        if displayLink == nil {
            position.snap(to: centers[selectedIndex])
            hasPlacedKnob = true
        }
        updateColors()
        applyAnimationState()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
            knobFill.layer?.backgroundColor = NSColor.white.cgColor
        }
    }

    /// Renders the current spring values: position, size (a lifted knob swells
    /// past the track like a lens) and how much of the white fill shows.
    private func applyAnimationState() {
        guard hasPlacedKnob else { return }
        let l = max(0, lift.value) // springs may dip slightly below 0
        let h = Self.trackHeight - Self.knobInset * 2
        var frame = NSRect(x: track.frame.minX + position.value - knobWidth / 2,
                           y: track.frame.minY + Self.knobInset, width: knobWidth, height: h)
        frame = frame.insetBy(dx: -5 * l, dy: -4 * l)

        CATransaction.begin()
        CATransaction.setDisableActions(true) // we drive every frame ourselves
        knob.frame = frame
        knob.cornerRadius = frame.height / 2
        knob.contentView?.layer?.cornerRadius = frame.height / 2
        let rest = Float(max(0, min(1, 1 - l)))
        knobFill.layer?.opacity = rest * rest       // fade the white out quickly, back in gently
        knobLabel.alphaValue = CGFloat(pow(rest, 3)) // label only reappears once nearly settled
        CATransaction.commit()
    }

    // MARK: Animation loop

    private func startDisplayLink() {
        guard displayLink == nil, window != nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common) // keeps running while the menu tracks events
        displayLink = link
        lastTimestamp = nil
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = lastTimestamp.map { link.timestamp - $0 } ?? (link.targetTimestamp - link.timestamp)
        lastTimestamp = link.timestamp
        let step = CGFloat(min(max(dt, 1.0 / 240), 1.0 / 30))
        position.advance(by: step)
        lift.advance(by: step)

        // Once the knob has (almost) arrived and nobody is holding it, let the
        // glass settle back into the white resting pill.
        if !holding, lift.target > 0, abs(position.value - position.target) < 2.5, abs(position.velocity) < 40 {
            lift.retarget(0, response: Self.settleDown.response, damping: Self.settleDown.damping)
            knobLabel.stringValue = stops[selectedIndex]
        }

        applyAnimationState()

        if !holding, position.isSettled(epsilon: 0.1), lift.isSettled(epsilon: 0.002) {
            position.snap(to: position.target)
            lift.snap(to: 0)
            applyAnimationState()
            stopDisplayLink()
        }
    }

    private func liftKnob() {
        lift.retarget(1, response: Self.liftUp.response, damping: Self.liftUp.damping)
        startDisplayLink()
    }

    private func move(to index: Int, response: Double = travel.response, damping: Double = travel.damping) {
        let changed = index != selectedIndex
        selectedIndex = index
        setAccessibilityValue(stops[index])
        position.retarget(stopCenters[index], response: response, damping: damping)
        startDisplayLink()
        if changed { onChange(index) }
    }

    // MARK: Interaction

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if knob.frame.insetBy(dx: -4, dy: -4).contains(point) {
            holding = true
            dragOffset = point.x - knob.frame.midX
            liftKnob()
        } else if track.frame.insetBy(dx: 0, dy: -6).contains(point) {
            // A single click: lift into glass, glide to the stop, settle back.
            liftKnob()
            move(to: nearestStop(toTrackX: point.x - track.frame.minX))
            commitIfNeeded()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragOffset else { return }
        let point = convert(event.locationInWindow, from: nil)
        let centers = stopCenters
        let x = min(max(point.x - dragOffset - track.frame.minX, centers.first!), centers.last!)
        // Follow the cursor through a stiff spring so the motion stays fluid.
        position.retarget(x, response: Self.follow.response, damping: Self.follow.damping)
        startDisplayLink()
        let nearest = nearestStop(toTrackX: x)
        if nearest != selectedIndex {
            selectedIndex = nearest
            setAccessibilityValue(stops[nearest])
            onChange(nearest)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard holding else { return }
        holding = false
        dragOffset = nil
        // Carry the drag's momentum into the final spring to the nearest stop.
        move(to: selectedIndex)
        commitIfNeeded()
    }

    private func nearestStop(toTrackX x: CGFloat) -> Int {
        let centers = stopCenters
        return centers.indices.min { abs(centers[$0] - x) < abs(centers[$1] - x) } ?? selectedIndex
    }

    private func commitIfNeeded() {
        guard selectedIndex != committedIndex else { return }
        committedIndex = selectedIndex
        onCommit(selectedIndex)
    }

    // MARK: Accessibility

    override func accessibilityPerformIncrement() -> Bool {
        guard selectedIndex < stops.count - 1 else { return false }
        liftKnob()
        move(to: selectedIndex + 1)
        commitIfNeeded()
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard selectedIndex > 0 else { return false }
        liftKnob()
        move(to: selectedIndex - 1)
        commitIfNeeded()
        return true
    }
}

/// A damped harmonic spring (unit mass), integrated per display frame.
/// `response` is the period of one oscillation in seconds; `damping` is the
/// damping ratio (1 = no overshoot, < 1 = a little bounce). Retargeting keeps
/// the current velocity, so interrupted motion stays continuous.
private struct Spring {
    var value: CGFloat
    var velocity: CGFloat = 0
    var target: CGFloat
    var response: Double
    var damping: Double

    init(value: CGFloat, target: CGFloat, response: Double, damping: Double) {
        self.value = value
        self.target = target
        self.response = response
        self.damping = damping
    }

    mutating func retarget(_ newTarget: CGFloat, response: Double, damping: Double) {
        target = newTarget
        self.response = response
        self.damping = damping
    }

    mutating func snap(to newValue: CGFloat) {
        value = newValue
        target = newValue
        velocity = 0
    }

    mutating func advance(by dt: CGFloat) {
        let stiffness = pow(2 * .pi / response, 2)
        let friction = 4 * .pi * damping / response
        // Sub-step for stability with stiff springs on slow frames.
        let steps = max(1, Int(ceil(dt / (1.0 / 480))))
        let h = Double(dt) / Double(steps)
        for _ in 0..<steps {
            let force = -stiffness * Double(value - target) - friction * Double(velocity)
            velocity += CGFloat(force * h)
            value += velocity * CGFloat(h)
        }
    }

    func isSettled(epsilon: CGFloat) -> Bool {
        abs(value - target) < epsilon && abs(velocity) < epsilon * 10
    }
}
