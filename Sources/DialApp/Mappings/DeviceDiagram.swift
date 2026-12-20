import SwiftUI

extension D100HControl {
    var icon: String {
        switch self {
        case .dialPress: "record.circle"
        case .counterclockwise, .heldCounterclockwise: "arrow.counterclockwise"
        case .clockwise, .heldClockwise: "arrow.clockwise"
        default: "button.horizontal"
        }
    }
}

struct DeviceDiagram: View {
    struct ShuttlePositions {
        var selection: VirtualShuttleControl?
        var livePosition: Int? = nil
        var mapped: Set<VirtualShuttleControl> = []
        let select: (VirtualShuttleControl) -> Void
    }

    static var drawingAspectRatio: CGFloat { D100HDrawing.size.width / D100HDrawing.size.height }

    struct PreviewConnection {
        let target: CGPoint
        var approach: CGPoint? = nil
    }

    static func previewConnection(for control: D100HControl, in frame: CGRect) -> PreviewConnection? {
        if control == .dialPress {
            let center = D100HDrawing.wheelCenter
            // Approach the rim below the lower side-button label.
            let y = center.y + 84
            return PreviewConnection(target: point(CGPoint(x: center.x + 123, y: y), in: frame),
                                     approach: point(CGPoint(x: D100HDrawing.size.width, y: y), in: frame))
        }
        guard let key = D100HDrawing.keys.first(where: { $0.control == control }) else { return nil }
        let bounds = key.path.boundingRect
        switch control {
        case .topLeft:
            return PreviewConnection(target: point(CGPoint(x: bounds.minX, y: bounds.midY), in: frame))
        case .topRight:
            return PreviewConnection(target: point(CGPoint(x: bounds.maxX, y: bounds.midY), in: frame))
        case .topMiddle:
            let scale = frame.width / D100HDrawing.size.width
            guard scale > 0 else { return nil }
            let labelBottom = labelLayout(in: key.labelFrame, scale: scale).frame.maxY
            // Approach from below the face seam and rise to the space below the label.
            let y = min(bounds.maxY - 2, max(bounds.maxY - 14, (labelBottom + 4) / scale))
            let approachY = D100HDrawing.faceSeam.boundingRect.midY + 16
            return PreviewConnection(target: point(CGPoint(x: bounds.midX, y: y), in: frame),
                                     approach: point(CGPoint(x: 0, y: approachY), in: frame))
        default:
            return PreviewConnection(target: point(CGPoint(x: bounds.midX, y: bounds.midY), in: frame))
        }
    }

    static func previewLabelFrames(in frame: CGRect) -> [CGRect] {
        let scale = frame.width / D100HDrawing.size.width
        let labels = D100HDrawing.keys.map(\.labelFrame) + [D100HDrawing.wheelLabelFrame]
        return labels.map { labelLayout(in: $0, scale: scale).frame.offsetBy(dx: frame.minX, dy: frame.minY) }
    }

    static func previewDetent(_ position: Int, in frame: CGRect) -> CGPoint {
        point(D100HDrawing.shuttlePoint(radius: previewDetentRadius, angle: VirtualShuttleControl.detentAngle(for: position)), in: frame)
    }

    static func previewTransition(from: Int, to: Int, in frame: CGRect) -> Path {
        let start = VirtualShuttleControl.detentAngle(for: from)
        let end = VirtualShuttleControl.detentAngle(for: to)
        return Path { path in
            path.addRelativeArc(center: point(D100HDrawing.wheelCenter, in: frame),
                                radius: previewDetentRadius * frame.width / D100HDrawing.size.width,
                                startAngle: .radians(start - .pi / 2), delta: .radians(end - start))
        }
    }

    private static let previewDetentRadius: CGFloat = 128

    private static func point(_ anchor: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + anchor.x * frame.width / D100HDrawing.size.width,
                y: frame.minY + anchor.y * frame.height / D100HDrawing.size.height)
    }

    let selection: D100HControl?
    let active: Set<D100HControl>
    var activeDialTurn: D100HControl?
    var compact = false
    var mapped: Set<D100HControl> = []
    var showsRotationControls = true
    var showsPhysicalLabels = true
    var shuttlePositions: ShuttlePositions?
    var selectedButtons: Set<D100HControl> = []
    var drawingMaxWidth: CGFloat?
    var drawingPadding: CGFloat = 8
    var select: ((D100HControl) -> Void)?

    var body: some View {
        VStack(spacing: compact ? 6 : 17) {
            drawing
            if showsRotationControls, select != nil {
                rotationControls
            }
        }
    }

    var rotationControls: some View {
        Grid(alignment: .leading, horizontalSpacing: compact ? 3 : 8, verticalSpacing: compact ? 3 : 7) {
            GridRow {
                Text("Turn")
                rotationButton(.counterclockwise, title: "Left")
                rotationButton(.clockwise, title: "Right")
            }
            GridRow {
                Text("Press and Turn")
                rotationButton(.heldCounterclockwise, title: "Left")
                rotationButton(.heldClockwise, title: "Right")
            }
        }
        .font(compact ? .caption : .callout)
        .foregroundStyle(.secondary)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var drawing: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / D100HDrawing.size.width

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    var context = context
                    context.scaleBy(x: scale, y: scale)
                    drawHousing(in: context)
                    drawWheel(in: context, scale: scale)
                }
                .accessibilityHidden(true)
                .allowsHitTesting(false)

                if showsPhysicalLabels {
                    ForEach(D100HDrawing.keys) { key in
                        physicalLabel(key.control, in: key.labelFrame, scale: scale)
                    }
                    physicalLabel(.dialPress, in: D100HDrawing.wheelLabelFrame, scale: scale)
                }

                if let select {
                    ForEach(D100HDrawing.keys) { key in
                        physicalHotspot(key.control, path: key.hitPath, scale: scale, select: select)
                    }
                    physicalHotspot(.dialPress, path: D100HDrawing.wheel, scale: scale, select: select)
                }
                if let shuttlePositions {
                    shuttleDetents(shuttlePositions, scale: scale)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .aspectRatio(D100HDrawing.size, contentMode: .fit)
        .frame(maxWidth: drawingMaxWidth ?? (compact ? 124 : 282))
        .padding(.horizontal, drawingPadding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ulanzi D100H")
        .accessibilityValue(shuttlePositions?.livePosition.map { VirtualShuttleControl.zone($0).mappingTitle }
                            ?? activeDialTurn?.displayName ?? "")
    }

    private func physicalLabel(_ control: D100HControl, in frame: CGRect, scale: CGFloat) -> some View {
        let highlighted = active.contains(control) || isSelected(control)
        let layout = Self.labelLayout(in: frame, scale: scale)
        let (alignment, textAlignment): (Alignment, TextAlignment) = switch control {
        case .upperLeft, .lowerLeft: (.leading, .leading)
        case .upperRight, .lowerRight: (.trailing, .trailing)
        default: (.center, .center)
        }
        return Text(verbatim: control.displayName)
            .font(.system(size: layout.fontSize, weight: .semibold))
            .fontWidth(compact && showsRotationControls ? .condensed : .standard)
            .foregroundStyle(highlighted ? Color.primary : Color.secondary)
            .multilineTextAlignment(textAlignment)
            .lineLimit(2)
            .minimumScaleFactor(0.72)
            .frame(width: layout.frame.width, height: layout.frame.height, alignment: alignment)
            .clipped()
            .position(x: layout.frame.midX, y: layout.frame.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private static func labelLayout(in frame: CGRect, scale: CGFloat) -> (frame: CGRect, fontSize: CGFloat) {
        let width = frame.width * scale
        let fontSize = min(max(8, 23 * scale), width / 2.5)
        let height = fontSize * 2.6
        return (CGRect(x: frame.midX * scale - width / 2, y: frame.midY * scale - height / 2,
                       width: width, height: height), fontSize)
    }

    private func drawHousing(in context: GraphicsContext) {
        let body = D100HDrawing.body
        context.fill(body, with: .color(.primary.opacity(0.045)))
        context.stroke(body, with: .color(.primary.opacity(0.30)), lineWidth: 3)
        context.stroke(D100HDrawing.faceSeam, with: .color(.primary.opacity(0.30)), lineWidth: 2.5)

        for key in D100HDrawing.keys {
            let isActive = active.contains(key.control)
            let highlighted = isActive || isSelected(key.control)
            let isMapped = mapped.contains(key.control)
            let tint = highlighted || isMapped ? Color.accentColor : .primary
            let fill = isActive ? 0.43 : highlighted ? 0.20 : isMapped ? 0.10 : 0.065
            context.fill(key.path, with: .color(tint.opacity(fill)))
            context.stroke(key.path, with: .color(tint.opacity(highlighted ? 0.93 : 0.34)),
                           style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        }

        context.fill(D100HDrawing.middleKeyBump, with: .color(.primary.opacity(0.27)))
        context.stroke(D100HDrawing.indicator, with: .color(.primary.opacity(0.39)), lineWidth: 2.5)
        context.fill(D100HDrawing.indicator, with: .color(.primary.opacity(0.10)))
    }

    private func drawWheel(in context: GraphicsContext, scale: CGFloat) {
        let liveDirection = shuttlePositions?.livePosition == nil ? rotationDirection(for: activeDialTurn) : nil
        let selectedDirection = rotationDirection(for: selection)
        let pressed = active.contains(.dialPress)
        let selected = selection == .dialPress
        context.fill(D100HDrawing.wheel, with: .color(.primary.opacity(0.08)))
        if pressed || selected || mapped.contains(.dialPress) {
            context.fill(D100HDrawing.wheel, with: .color(.accentColor.opacity(pressed ? 0.30 : selected ? 0.15 : 0.10)))
        }
        for direction in [-1, 1] {
            let live = liveDirection == direction
            let selected = selectedDirection == direction
            let assigned = mapped.contains { rotationDirection(for: $0) == direction }
            if live || selected || assigned {
                let opacity = live ? 0.34 : selected ? (compact ? 0.28 : 0.17) : 0.10
                let half = direction < 0 ? D100HDrawing.leftWheelHalf : D100HDrawing.rightWheelHalf
                context.fill(half, with: .color(.accentColor.opacity(opacity)))
            }
        }
        let rim = pressed || selected ? Color.accentColor : .primary.opacity(0.42)
        context.stroke(D100HDrawing.wheel, with: .color(rim), lineWidth: 3)
        context.stroke(D100HDrawing.wheelRim, with: .color(.primary.opacity(0.30)), lineWidth: 2)
        context.stroke(D100HDrawing.grip, with: .color(.primary.opacity(0.26)),
                       style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        context.fill(D100HDrawing.thumbWell, with: .color(.primary.opacity(0.10)))
        context.stroke(D100HDrawing.thumbWell, with: .color(.primary.opacity(0.30)), lineWidth: 2)

        let fontSize = max(21, 7 / max(scale, 0.2))
        let center = D100HDrawing.wheelCenter
        for direction in [-1, 1] {
            let emphasized = liveDirection == direction || selectedDirection == direction
            let offset = CGFloat(direction) * D100HDrawing.wheelRimRadius * 0.79
            context.draw(
                Text(Image(systemName: direction < 0 ? "chevron.left" : "chevron.right"))
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(emphasized ? Color.primary : Color.secondary),
                at: CGPoint(x: center.x + offset, y: center.y - 4)
            )
        }
    }

    private func rotationDirection(for control: D100HControl?) -> Int? {
        switch control {
        case .counterclockwise, .heldCounterclockwise: -1
        case .clockwise, .heldClockwise: 1
        default: nil
        }
    }

    private func shuttleDetents(_ shuttle: ShuttlePositions, scale: CGFloat) -> some View {
        let selected = shuttle.selection?.destinationPosition
        let position = shuttle.livePosition ?? selected
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                var context = context
                context.scaleBy(x: scale, y: scale)
                for detent in VirtualShuttleControl.zoneRange {
                    let lit = position.map { VirtualShuttleControl.detent(detent, isLitThrough: $0) } ?? false
                    let endpoint = detent == selected || detent == shuttle.livePosition
                    let mapped = shuttle.mapped.contains(.zone(detent))
                    let angle = VirtualShuttleControl.detentAngle(for: detent)
                    let mark = Path { path in
                        path.move(to: D100HDrawing.shuttlePoint(radius: endpoint ? 122 : lit ? 127 : 132, angle: angle))
                        path.addLine(to: D100HDrawing.shuttlePoint(radius: 143, angle: angle))
                    }
                    context.stroke(mark, with: .color(.accentColor.opacity(endpoint || lit ? 1 : mapped ? 0.74 : 0.45)),
                                   style: StrokeStyle(lineWidth: endpoint ? 8 : 6, lineCap: .round))
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)

            ForEach(VirtualShuttleControl.zoneRange, id: \.self) { detent in
                let control = VirtualShuttleControl.zone(detent)
                hotspot(D100HDrawing.shuttleHitArea(for: detent), scale: scale,
                        title: control.mappingTitle, selected: shuttle.selection == control) {
                    shuttle.select(control)
                }
                .accessibilityValue(shuttle.mapped.contains(control) ? String(localized: "Mapped") : "")
            }
        }
    }

    private func physicalHotspot(_ control: D100HControl, path: Path, scale: CGFloat,
                                 select: @escaping (D100HControl) -> Void) -> some View {
        hotspot(path, scale: scale, title: control.displayName, selected: isSelected(control)) {
            select(control)
        }
    }

    private func hotspot(_ path: Path, scale: CGFloat, title: String, selected: Bool,
                         action: @escaping () -> Void) -> some View {
        let bounds = path.boundingRect
        let width = bounds.width * scale
        let height = bounds.height * scale
        let hitArea = path.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            .applying(CGAffineTransform(scaleX: scale, y: scale))

        return Button(action: action) {
            hitArea.fill(.clear)
                .frame(width: width, height: height)
                .contentShape(hitArea)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
        .position(x: bounds.midX * scale, y: bounds.midY * scale)
    }

    private func isSelected(_ control: D100HControl) -> Bool {
        selection == control || selectedButtons.contains(control)
    }

    private func rotationButton(_ control: D100HControl, title: LocalizedStringKey) -> some View {
        let selected = isSelected(control)
        let live = active.contains(control)
        let hasMapping = mapped.contains(control)
        let emphasized = selected || live
        let color = emphasized || hasMapping ? Color.accentColor : Color.secondary
        let tint = color.opacity(live ? 0.30 : selected ? 0.18 : 0.10)
        let shape = RoundedRectangle(cornerRadius: 6)

        return Button { select?(control) } label: {
            HStack(spacing: compact ? 3 : 4) {
                Image(systemName: control.icon)
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .fontWeight(emphasized ? .semibold : .regular)
            .foregroundStyle(emphasized ? Color.accentColor : Color.primary)
            .padding(.horizontal, compact ? 5 : 8)
            .frame(minWidth: compact ? 49 : 67, minHeight: compact ? 22 : 28)
            .nativeSettingsGlass(in: shape, tint: emphasized ? tint : nil, fallback: tint)
            .overlay {
                if selected { shape.strokeBorder(Color.accentColor) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(control.displayName)
        .accessibilityValue(hasMapping ? String(localized: "Mapped") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(control.displayName)
    }
}

struct DeviceSidebarIcon: View {
    var body: some View {
        Canvas { context, size in
            let drawingSize = D100HDrawing.size
            let scale = min((size.width - 2) / drawingSize.width, (size.height - 2) / drawingSize.height)
            let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                              tx: (size.width - drawingSize.width * scale) / 2,
                                              ty: (size.height - drawingSize.height * scale) / 2)
            let paths = [D100HDrawing.body, D100HDrawing.faceSeam, D100HDrawing.wheel]
            for path in paths {
                context.stroke(path.applying(transform), with: .foreground,
                               style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
            }
            context.fill(D100HDrawing.thumbWell.applying(transform), with: .foreground)
        }
        .accessibilityHidden(true)
    }
}

private enum D100HDrawing {
    struct Key: Identifiable {
        let control: D100HControl
        let path: Path
        var isSideKey = false
        var id: D100HControl { control }

        var labelFrame: CGRect {
            let bounds = path.boundingRect
            guard isSideKey else { return bounds.insetBy(dx: 10, dy: 0) }
            // The side buttons are edge-on in this view. Their names sit just inside the housing.
            let width: CGFloat = 82
            let inset: CGFloat = 20
            let x = bounds.midX < wheelCenter.x ? inset : size.width - inset - width
            return CGRect(x: x, y: bounds.minY, width: width, height: bounds.height)
        }

        var hitPath: Path {
            isSideKey ? Path(path.boundingRect.union(labelFrame)) : path
        }
    }

    // Top view, with the pack of three face keys at the far end.
    // Match these coordinates in the interactive site drawing.
    static let size = CGSize(width: 528, height: 583)
    static let body = Path { path in
        path.move(to: CGPoint(x: 58, y: 2))
        path.addLine(to: CGPoint(x: 470, y: 2))
        path.addQuadCurve(to: CGPoint(x: 515, y: 53), control: CGPoint(x: 515, y: 3))
        path.addLine(to: CGPoint(x: 515, y: 523))
        path.addQuadCurve(to: CGPoint(x: 467, y: 581), control: CGPoint(x: 515, y: 582))
        path.addLine(to: CGPoint(x: 61, y: 581))
        path.addQuadCurve(to: CGPoint(x: 13, y: 523), control: CGPoint(x: 13, y: 582))
        path.addLine(to: CGPoint(x: 13, y: 53))
        path.addQuadCurve(to: CGPoint(x: 58, y: 2), control: CGPoint(x: 13, y: 3))
        path.closeSubpath()
    }

    static let faceSeam = Path { path in
        path.move(to: CGPoint(x: 14, y: 161))
        path.addLine(to: CGPoint(x: 514, y: 161))
    }

    static let keys: [Key] = {
        let topLeft = Path { path in
            path.move(to: CGPoint(x: 176, y: 9))
            path.addLine(to: CGPoint(x: 59, y: 9))
            path.addQuadCurve(to: CGPoint(x: 20, y: 52), control: CGPoint(x: 21, y: 10))
            path.addLine(to: CGPoint(x: 20, y: 149))
            path.addQuadCurve(to: CGPoint(x: 26, y: 155), control: CGPoint(x: 20, y: 155))
            path.addLine(to: CGPoint(x: 176, y: 155))
            path.closeSubpath()
        }
        let topMiddle = Path(roundedRect: CGRect(x: 181, y: 9, width: 166, height: 146),
                             cornerRadius: 3)
        let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 528, ty: 0)
        let sideUpper = Path { path in
            path.move(to: CGPoint(x: 15, y: 172))
            path.addLine(to: CGPoint(x: 4, y: 172))
            path.addQuadCurve(to: CGPoint(x: 3, y: 283), control: CGPoint(x: 7, y: 196))
            path.addQuadCurve(to: CGPoint(x: 7, y: 291), control: CGPoint(x: 2, y: 290))
            path.addLine(to: CGPoint(x: 15, y: 291))
            path.closeSubpath()
        }
        let sideLower = Path { path in
            path.move(to: CGPoint(x: 15, y: 306))
            path.addLine(to: CGPoint(x: 7, y: 306))
            path.addQuadCurve(to: CGPoint(x: 4, y: 314), control: CGPoint(x: 4, y: 306))
            path.addQuadCurve(to: CGPoint(x: 2, y: 429), control: CGPoint(x: 7, y: 393))
            path.addLine(to: CGPoint(x: 15, y: 429))
            path.closeSubpath()
        }
        return [
            Key(control: .topLeft, path: topLeft),
            Key(control: .topMiddle, path: topMiddle),
            Key(control: .topRight, path: topLeft.applying(mirror)),
            Key(control: .upperLeft, path: sideUpper, isSideKey: true),
            Key(control: .upperRight, path: sideUpper.applying(mirror), isSideKey: true),
            Key(control: .lowerLeft, path: sideLower, isSideKey: true),
            Key(control: .lowerRight, path: sideLower.applying(mirror), isSideKey: true)
        ]
    }()

    static let middleKeyBump = Path(roundedRect: CGRect(x: 231, y: 28, width: 66, height: 8), cornerRadius: 4)
    static let indicator = circle(x: 403, y: 196, radius: 7)
    static let wheelCenter = CGPoint(x: 264, y: 370)
    static let wheelLabelFrame = CGRect(x: wheelCenter.x - 80, y: wheelCenter.y - 22, width: 160, height: 44)
    static let wheel = circle(x: wheelCenter.x, y: wheelCenter.y, radius: 157)
    static let wheelRimRadius: CGFloat = 147
    static let wheelRim = circle(x: wheelCenter.x, y: wheelCenter.y, radius: wheelRimRadius)
    static let thumbWell = circle(x: wheelCenter.x, y: wheelCenter.y - 83, radius: 33)
    static let leftWheelHalf = wheelHalf(direction: -1)
    static let rightWheelHalf = wheelHalf(direction: 1)

    private static func wheelHalf(direction: Int) -> Path {
        Path { path in
            path.addRelativeArc(center: wheelCenter, radius: wheelRimRadius,
                                startAngle: .degrees(-90), delta: .degrees(Double(direction) * 180))
            path.closeSubpath()
        }
    }

    static func shuttlePoint(radius: CGFloat, angle: Double) -> CGPoint {
        CGPoint(x: wheelCenter.x + radius * sin(angle), y: wheelCenter.y - radius * cos(angle))
    }

    static func shuttleHitArea(for detent: Int) -> Path {
        let step = VirtualShuttleControl.detentAngle(for: 1)
        let start = Angle.radians(VirtualShuttleControl.detentAngle(for: detent) - .pi / 2 - step / 2)
        let sweep = Angle.radians(step)
        return Path { path in
            path.addRelativeArc(center: wheelCenter, radius: 163, startAngle: start, delta: sweep)
            path.addRelativeArc(center: wheelCenter, radius: 118, startAngle: start + sweep, delta: -sweep)
            path.closeSubpath()
        }
    }

    static let grip = Path { path in
        for index in 0..<120 {
            let angle = 2 * CGFloat.pi * CGFloat(index) / 120
            let dx = cos(angle)
            let dy = sin(angle)
            path.move(to: CGPoint(x: wheelCenter.x + 150 * dx, y: wheelCenter.y + 150 * dy))
            path.addLine(to: CGPoint(x: wheelCenter.x + 155 * dx, y: wheelCenter.y + 155 * dy))
        }
    }

    private static func circle(x: CGFloat, y: CGFloat, radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
    }
}
