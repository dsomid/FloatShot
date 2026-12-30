import AVFoundation
import AppKit
import ScreenCaptureKit

// Run through test.sh. Uses the app's own code on drawn pictures; captures nothing from the screen.

func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { exit(1) }
}

@MainActor
func picture(_ width: Int, _ height: Int, lines: [(String, CGFloat)] = [], fontSize: CGFloat = 48) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    for (text, y) in lines {
        (text as NSString).draw(at: NSPoint(x: 40, y: y), withAttributes: [.font: NSFont.boldSystemFont(ofSize: fontSize), .foregroundColor: NSColor.black])
    }
    NSGraphicsContext.current = nil
    return context.makeImage()!
}

@main
enum Checks {
    @MainActor static func drag(_ view: ShotView, from a: NSPoint, to b: NSPoint) {
        func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, a))
        view.mouseDragged(with: event(.leftMouseDragged, b))
        view.mouseUp(with: event(.leftMouseUp, b))
    }

    @MainActor static func shot(in panel: FloatingPanel) -> ShotView { panel.contentView!.subviews.compactMap { $0 as? ShotView }.first! }

    static func read(_ image: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { done in OCR.recognize(image) { done.resume(with: $0) } }
    }

    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])

        for (width, height) in [(200, 100), (1600, 800), (100, 1800)] {
            let panel = FloatingPanel(image: picture(width, height), scale: 2, origin: .zero)
            let rep = panel.annotatedImage()!
            check(rep.pixelsWide == width && rep.pixelsHigh == height, "a \(width)x\(height) capture is saved at that size")
            check(panel.frame.height <= NSScreen.main!.frame.height, "its window fits on the screen (\(Int(panel.frame.height)) points)")
        }

        let image = picture(1200, 600, lines: [("VISIBLE WORDS", 420), ("SECRET 4821", 120)])
        let panel = FloatingPanel(image: image, scale: 2, origin: .zero), view = shot(in: panel)
        let start = Date()
        check(try await read(view.redacted(image)).contains("4821"), "text is read before blurring")
        // This program is new to macOS on every run, just like the app after an update.
        check(Date().timeIntervalSince(start) < 5, "the first text recognition is quick (\(String(format: "%.1f", Date().timeIntervalSince(start))) s)")
        view.mode = .blur
        drag(view, from: NSPoint(x: 5, y: 45), to: NSPoint(x: 400, y: 110))
        let hidden = try await read(view.redacted(image))
        check(hidden.contains("VISIBLE") && !hidden.contains("4821") && !hidden.contains("SECRET"), "blurred text is not read: \(hidden)")
        let copied = try await read(panel.annotatedImage()!.cgImage!)
        check(copied.contains("VISIBLE") && !copied.contains("4821"), "blurred text is not in the copied image")
        view.undo()
        check(try await read(view.redacted(image)).contains("4821"), "undoing the blur brings the text back")

        view.mode = .draw
        drag(view, from: NSPoint(x: 300, y: 150), to: NSPoint(x: 500, y: 150))
        let ink = panel.annotatedImage()!.colorAt(x: 800, y: 300)!
        check(ink.redComponent > 0.8 && ink.greenComponent < 0.5, "drawings are saved in the right place")

        let ownWindow = shot(in: FloatingPanel(image: image, scale: 2, origin: .zero))
        ownWindow.mode = .blur
        drag(ownWindow, from: NSPoint(x: 5, y: 45), to: NSPoint(x: 400, y: 110))
        ownWindow.mode = .draw
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                       windowNumber: ownWindow.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        ownWindow.mouseDown(with: click)
        ownWindow.mouseUp(with: click)
        ownWindow.undo()
        check(ownWindow.redacted(image) === image, "a click without a drag is not an undo step")

        let screen = picture(3600, 2200, lines: [("SMALL WORDS 77", 2100)], fontSize: 26)
        check(try await read(screen).contains("77"), "small text on a large, empty screen is found")

        view.mode = .text
        drag(view, from: NSPoint(x: 50, y: 20), to: NSPoint(x: 50, y: 20))
        let texts = try await read(panel.annotatedImage()!.cgImage!)
        check(!texts.lowercased().contains("type a note"), "an empty note is not saved")

        try await recording(in: folder)
        exit(0)
    }

    static func recording(in folder: URL) async throws {
        let recorder = ScreenRecorder()
        try recorder.prepareWriter(url: folder.appendingPathComponent("test.mov"), width: 640, height: 480)
        let stream = SCStream(filter: SCContentFilter(), configuration: SCStreamConfiguration(), delegate: nil)
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels!, formatDescriptionOut: &format)
        for _ in 0..<5 {
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
            var frame: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels!, formatDescription: format!, sampleTiming: &timing, sampleBufferOut: &frame)
            let info = unsafeBitCast(CFArrayGetValueAtIndex(CMSampleBufferGetSampleAttachmentsArray(frame!, createIfNecessary: true)!, 0), to: CFMutableDictionary.self) as NSMutableDictionary
            info[SCStreamFrameInfo.status.rawValue] = SCFrameStatus.complete.rawValue
            recorder.stream(stream, didOutputSampleBuffer: frame!, of: .screen)
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 2_000_000_000) // nothing changes on the screen
        let url = try await recorder.stop()
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        check(seconds > 2 && seconds < 3.5, "a recording keeps its full length when the screen stands still (\(String(format: "%.1f", seconds)) s)")
    }
}
