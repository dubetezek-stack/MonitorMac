import AppKit
import Foundation
import Darwin

@MainActor
final class DockIconManager: ObservableObject {
    static let shared = DockIconManager()

    private enum DefaultsKey {
        static let enabled = "MonitorMac.LiveDockIconEnabled"
    }

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: DefaultsKey.enabled)
            if isEnabled {
                lastRenderTime = 0
                lastStateKey = nil
                refreshNow(snapshot: AppDelegate.shared?.store.snapshot)
            } else {
                lastStateKey = nil
                if let app = NSApp {
                    app.applicationIconImage = nil
                }
            }
        }
    }

    private struct RenderKey: Equatable {
        let cpuBucket: Int
        let gpuBucket: Int
        let ramBucket: Int
        let pressureLevel: Int
    }

    private var lastStateKey: RenderKey?
    private var lastRenderTime: TimeInterval = 0

    private init() {
        if UserDefaults.standard.object(forKey: DefaultsKey.enabled) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.enabled)
        }
    }

    func update(snapshot: TelemetrySnapshot, force: Bool = false) {
        guard isEnabled else { return }
        guard let app = NSApp, app.activationPolicy() == .regular else { return }

        let cpu = min(max(snapshot.cpuTotalPercent, 0), 100)
        let gpu = min(max(snapshot.gpuDevicePercent, 0), 100)
        let ram = min(max(snapshot.memoryPressurePercent ?? snapshot.memoryUsedPercent, 0), 100) // pressão, não uso
        let pressure = snapshot.memoryPressureLevel

        let key = RenderKey(
            cpuBucket: Int((cpu / 2.0).rounded()),
            gpuBucket: Int((gpu / 2.0).rounded()),
            ramBucket: Int((ram / 2.0).rounded()),
            pressureLevel: pressure
        )

        let now = ProcessInfo.processInfo.systemUptime
        if !force {
            if key == lastStateKey { return }
            if (now - lastRenderTime) < 0.9 { return }
        }

        lastStateKey = key
        lastRenderTime = now
        app.applicationIconImage = Self.renderIconImage(
            cpuPercent: cpu,
            gpuPercent: gpu,
            ramPercent: ram,
            memoryPressureLevel: pressure
        )
    }

    func refreshNow(snapshot: TelemetrySnapshot?) {
        guard isEnabled else {
            NSApp?.applicationIconImage = nil
            return
        }
        guard let snapshot else { return }
        update(snapshot: snapshot, force: true)
    }

    // MARK: - CoreGraphics Renderer (256x256 px Retina)

    static func renderIconImage(
        cpuPercent: Double,
        gpuPercent: Double,
        ramPercent: Double,
        memoryPressureLevel: Int
    ) -> NSImage {
        let pxSize = 256
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxSize,
            pixelsHigh: pxSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSApp?.applicationIconImage ?? NSImage()
        }
        rep.size = NSSize(width: 128, height: 128)

        guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
            return NSImage()
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let cg = nsCtx.cgContext
        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)
        cg.clear(CGRect(x: 0, y: 0, width: 256, height: 256))

        // 1. Scale from 128pt logical size to 256px drawing canvas
        cg.saveGState()
        cg.scaleBy(x: 0.5, y: 0.5)

        // macOS Squircle Base (20..236, radius 48)
        let baseRect = CGRect(x: 20, y: 20, width: 216, height: 216)
        let basePath = CGPath(roundedRect: baseRect, cornerWidth: 48, cornerHeight: 48, transform: nil)

        // Outer drop shadow
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -5), blur: 14, color: srgb(0x000000, alpha: 0.55).cgColor)
        cg.addPath(basePath)
        cg.setFillColor(srgb(0x111319).cgColor)
        cg.fillPath()
        cg.restoreGState()

        // Dark metallic vertical gradient inside squircle
        cg.saveGState()
        cg.addPath(basePath)
        cg.clip()
        if let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [srgb(0x242935).cgColor, srgb(0x111319).cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            cg.drawLinearGradient(
                grad,
                start: CGPoint(x: 128, y: baseRect.maxY),
                end: CGPoint(x: 128, y: baseRect.minY),
                options: []
            )
        }
        cg.restoreGState()

        // Subtle glass rim stroke
        cg.saveGState()
        cg.addPath(basePath)
        cg.setStrokeColor(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14).cgColor)
        cg.setLineWidth(1.5)
        cg.strokePath()
        cg.restoreGState()

        // 2. Upper Two Vertical Columns (CPU left, GPU right)
        let cpuVal = min(max(cpuPercent, 0), 100)
        let gpuVal = min(max(gpuPercent, 0), 100)
        let cpuColor = cpuUsageColor(cpuVal)
        let gpuColor = gpuUsageColor(gpuVal)

        drawVerticalMeterColumn(
            cg: cg,
            label: "CPU",
            percent: cpuVal,
            trackRect: CGRect(x: 40, y: 98, width: 78, height: 96),
            headerCenterX: 79,
            headerRect: CGRect(x: 38, y: 197, width: 82, height: 22),
            color: cpuColor
        )
        drawVerticalMeterColumn(
            cg: cg,
            label: "GPU",
            percent: gpuVal,
            trackRect: CGRect(x: 138, y: 98, width: 78, height: 96),
            headerCenterX: 177,
            headerRect: CGRect(x: 136, y: 197, width: 82, height: 22),
            color: gpuColor
        )

        // 3. Bottom Horizontal RAM Bar (colored by Memory Pressure)
        let ramVal = min(max(ramPercent, 0), 100)
        let ramColor = ramPressureColor(level: memoryPressureLevel, ramPercent: ramVal)
        drawHorizontalRAMBar(
            cg: cg,
            ramPercent: ramVal,
            color: ramColor
        )

        cg.restoreGState()
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: 128, height: 128))
        image.addRepresentation(rep)
        return image
    }

    private static func drawVerticalMeterColumn(
        cg: CGContext,
        label: String,
        percent: Double,
        trackRect: CGRect,
        headerCenterX: CGFloat,
        headerRect: CGRect,
        color: NSColor
    ) {
        // Header label ("CPU" / "GPU")
        let headerStyle = NSMutableParagraphStyle()
        headerStyle.alignment = .center
        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 19, weight: .bold),
            .foregroundColor: NSColor(srgbRed: 0.90, green: 0.92, blue: 0.96, alpha: 0.92),
            .paragraphStyle: headerStyle
        ]
        (label as NSString).draw(in: headerRect, withAttributes: headerAttrs)

        // Recessed dark meter track
        let trackPath = CGPath(roundedRect: trackRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        cg.saveGState()
        cg.addPath(trackPath)
        cg.setFillColor(srgb(0x090B10).cgColor)
        cg.fillPath()
        cg.restoreGState()

        // Fill bar clipped inside track
        cg.saveGState()
        cg.addPath(trackPath)
        cg.clip()

        let fillFraction = CGFloat(percent / 100.0)
        let barHeight = max(8.0, trackRect.height * fillFraction)
        let barRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: trackRect.width, height: barHeight)

        if let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [darken(color, factor: 0.62).cgColor, color.cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            cg.saveGState()
            cg.clip(to: barRect)
            cg.drawLinearGradient(
                grad,
                start: CGPoint(x: barRect.midX, y: barRect.minY),
                end: CGPoint(x: barRect.midX, y: barRect.maxY),
                options: []
            )
            cg.restoreGState()
        }

        // Bright 2.5px top cap highlight
        cg.setFillColor(lighten(color, factor: 0.42).cgColor)
        cg.fill(CGRect(x: barRect.minX, y: barRect.maxY - 2.5, width: barRect.width, height: 2.5))

        // Faint horizontal tick lines at 25%, 50%, 75%
        cg.setStrokeColor(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.11).cgColor)
        cg.setLineWidth(1.0)
        for frac in [CGFloat(0.25), 0.50, 0.75] {
            let y = trackRect.minY + trackRect.height * frac
            cg.move(to: CGPoint(x: trackRect.minX + 2, y: y))
            cg.addLine(to: CGPoint(x: trackRect.maxX - 2, y: y))
            cg.strokePath()
        }
        cg.restoreGState()

        // Track hairline border
        cg.saveGState()
        cg.addPath(trackPath)
        cg.setStrokeColor(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16).cgColor)
        cg.setLineWidth(1.2)
        cg.strokePath()
        cg.restoreGState()

        // Centered bold percentage readout inside track
        let pctStr = "\(Int(percent.rounded()))%"
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.85)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 3
        let pctStyle = NSMutableParagraphStyle()
        pctStyle.alignment = .center
        let pctFont = NSFont.monospacedDigitSystemFont(ofSize: percent >= 99.5 ? 20 : 22, weight: .bold)
        let pctAttrs: [NSAttributedString.Key: Any] = [
            .font: pctFont,
            .foregroundColor: NSColor.white,
            .paragraphStyle: pctStyle,
            .shadow: shadow
        ]
        let textHeight: CGFloat = 26
        let textRect = CGRect(
            x: trackRect.minX - 2,
            y: trackRect.midY - textHeight / 2.0 + 1.0,
            width: trackRect.width + 4,
            height: textHeight
        )
        _ = headerCenterX
        (pctStr as NSString).draw(in: textRect, withAttributes: pctAttrs)
    }

    private static func drawHorizontalRAMBar(
        cg: CGContext,
        ramPercent: Double,
        color: NSColor
    ) {
        // Row above bar (y: 65..85): "Pressão" left, "XX%" right
        let leftAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 17, weight: .bold),
            .foregroundColor: NSColor(srgbRed: 0.90, green: 0.92, blue: 0.96, alpha: 0.92)
        ]
        ("Pressão" as NSString).draw(in: CGRect(x: 39, y: 64, width: 96, height: 22), withAttributes: leftAttrs)

        let rightStyle = NSMutableParagraphStyle()
        rightStyle.alignment = .right
        let rightAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .bold),
            .foregroundColor: lighten(color, factor: 0.14),
            .paragraphStyle: rightStyle
        ]
        ("\(Int(ramPercent.rounded()))%" as NSString).draw(
            in: CGRect(x: 140, y: 64, width: 77, height: 22),
            withAttributes: rightAttrs
        )

        // Recessed horizontal track (38..218, 38..60)
        let trackRect = CGRect(x: 38, y: 38, width: 180, height: 22)
        let trackPath = CGPath(roundedRect: trackRect, cornerWidth: 7, cornerHeight: 7, transform: nil)

        cg.saveGState()
        cg.addPath(trackPath)
        cg.setFillColor(srgb(0x090B10).cgColor)
        cg.fillPath()
        cg.restoreGState()

        // Horizontal fill clipped inside track
        cg.saveGState()
        cg.addPath(trackPath)
        cg.clip()

        let fillFraction = CGFloat(ramPercent / 100.0)
        let fillW = max(14.0, trackRect.width * fillFraction)
        let fillRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: fillW, height: trackRect.height)

        if let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [darken(color, factor: 0.72).cgColor, color.cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            cg.saveGState()
            cg.clip(to: fillRect)
            cg.drawLinearGradient(
                grad,
                start: CGPoint(x: fillRect.minX, y: fillRect.midY),
                end: CGPoint(x: fillRect.maxX, y: fillRect.midY),
                options: []
            )
            cg.restoreGState()
        }

        // Subtle right-edge leading glow
        cg.setFillColor(lighten(color, factor: 0.35).cgColor)
        cg.fill(CGRect(x: fillRect.maxX - 2.5, y: fillRect.minY, width: 2.5, height: fillRect.height))

        // Subtle vertical quarter ticks
        cg.setStrokeColor(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.10).cgColor)
        cg.setLineWidth(1.0)
        for frac in [CGFloat(0.25), 0.50, 0.75] {
            let x = trackRect.minX + trackRect.width * frac
            cg.move(to: CGPoint(x: x, y: trackRect.minY + 2))
            cg.addLine(to: CGPoint(x: x, y: trackRect.maxY - 2))
            cg.strokePath()
        }
        cg.restoreGState()

        // Hairline border
        cg.saveGState()
        cg.addPath(trackPath)
        cg.setStrokeColor(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16).cgColor)
        cg.setLineWidth(1.2)
        cg.strokePath()
        cg.restoreGState()
    }

    // MARK: - Color Ramps

    static func cpuUsageColor(_ pct: Double) -> NSColor {
        if pct >= 90 { return srgb(0xEF4444) }      // Red
        if pct >= 75 { return srgb(0xFF7A2F) }      // Orange
        if pct >= 50 { return srgb(0xF5A623) }      // Amber
        return srgb(0x3B9EFF)                        // Sky Blue
    }

    static func gpuUsageColor(_ pct: Double) -> NSColor {
        if pct >= 90 { return srgb(0xEF4444) }      // Red
        if pct >= 75 { return srgb(0xFF7A2F) }      // Orange
        if pct >= 50 { return srgb(0xF5A623) }      // Amber
        return srgb(0x30D158)                        // Emerald Green
    }

    static func ramPressureColor(level: Int, ramPercent: Double) -> NSColor {
        switch level {
        case 4...: return srgb(0xEF4444)            // Critical (Red)
        case 2: return srgb(0xEAB308)               // Warn (Yellow/Amber)
        default: return srgb(0x22C55E)              // Normal (Green)
        }
    }

    private static func srgb(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    private static func darken(_ color: NSColor, factor: CGFloat) -> NSColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        return NSColor(
            srgbRed: c.redComponent * factor,
            green: c.greenComponent * factor,
            blue: c.blueComponent * factor,
            alpha: c.alphaComponent
        )
    }

    private static func lighten(_ color: NSColor, factor: CGFloat) -> NSColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        return NSColor(
            srgbRed: min(c.redComponent + (1 - c.redComponent) * factor, 1),
            green: min(c.greenComponent + (1 - c.greenComponent) * factor, 1),
            blue: min(c.blueComponent + (1 - c.blueComponent) * factor, 1),
            alpha: c.alphaComponent
        )
    }

    // MARK: - CLI Preview Helper

    static func renderPreviewSamplesAndExit(outputDir: String) -> Never {
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let samples: [(name: String, cpu: Double, gpu: Double, ram: Double, pressure: Int)] = [
            ("dock_normal.png", 24, 38, 52, 1),
            ("dock_warn.png", 68, 82, 79, 2),
            ("dock_critical.png", 95, 99, 93, 4)
        ]

        for s in samples {
            let img = renderIconImage(
                cpuPercent: s.cpu,
                gpuPercent: s.gpu,
                ramPercent: s.ram,
                memoryPressureLevel: s.pressure
            )
            guard let tiff = img.tiffRepresentation,
                  let bmp = NSBitmapImageRep(data: tiff),
                  let png = bmp.representation(using: .png, properties: [:]) else {
                fputs("Failed to encode \(s.name)\n", stderr)
                Darwin.exit(1)
            }
            let outURL = dirURL.appendingPathComponent(s.name)
            do {
                try png.write(to: outURL, options: .atomic)
                print("Wrote \(outURL.path) (\(png.count) bytes)")
            } catch {
                fputs("Failed writing \(outURL.path): \(error)\n", stderr)
                Darwin.exit(1)
            }
        }
        Darwin.exit(0)
    }
}
