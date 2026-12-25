import AppKit

/// Menu bar mark drawn from the VPNToris shield: outlined while idle, solid once a
/// tunnel is up. A template image, so it follows the menu bar's own colours.
enum StatusIcon {
    enum State: Equatable { case idle, busy, connected, attention }

    static func image(_ state: State) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()
            let shield = NSBezierPath()
            shield.move(to: NSPoint(x: 9, y: 1.4))
            shield.curve(to: NSPoint(x: 15.6, y: 4.1), controlPoint1: NSPoint(x: 10.7, y: 3.0), controlPoint2: NSPoint(x: 13.0, y: 3.8))
            shield.curve(to: NSPoint(x: 9, y: 16.8), controlPoint1: NSPoint(x: 15.8, y: 9.6), controlPoint2: NSPoint(x: 13.4, y: 14.2))
            shield.curve(to: NSPoint(x: 2.4, y: 4.1), controlPoint1: NSPoint(x: 4.6, y: 14.2), controlPoint2: NSPoint(x: 2.2, y: 9.6))
            shield.curve(to: NSPoint(x: 9, y: 1.4), controlPoint1: NSPoint(x: 5.0, y: 3.8), controlPoint2: NSPoint(x: 7.3, y: 3.0))
            shield.close()
            let mark = NSBezierPath()
            mark.move(to: NSPoint(x: 5.9, y: 6.4))
            mark.line(to: NSPoint(x: 9, y: 12.2))
            mark.line(to: NSPoint(x: 12.1, y: 6.4))
            mark.lineWidth = 1.7
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            shield.lineWidth = 1.4
            shield.lineJoinStyle = .round
            switch state {
            case .connected:
                shield.fill()
                shield.stroke()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                mark.stroke()
            case .idle:
                shield.stroke()
                mark.stroke()
            case .busy:
                shield.setLineDash([2.6, 2.2], count: 2, phase: 0)
                shield.stroke()
                mark.stroke()
            case .attention:
                shield.stroke()
                NSBezierPath(roundedRect: NSRect(x: 8.15, y: 5.2, width: 1.7, height: 5.0), xRadius: 0.85, yRadius: 0.85).fill()
                NSBezierPath(ovalIn: NSRect(x: 8.0, y: 11.3, width: 2.0, height: 2.0)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
