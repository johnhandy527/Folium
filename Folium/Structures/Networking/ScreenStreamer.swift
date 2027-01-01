//
//  ScreenStreamer.swift
//  Folium
//
//  Citra style cores (Cytrus included) render straight into a `CAMetalLayer`,
//  which leaves the app with no frame callback to forward to a guest. ReplayKit
//  can read what the app is actually putting on screen, so 3DS multiplayer
//  streams the two emulated screens from there instead.
//

import CoreImage
import CoreMedia
import Foundation
import QuartzCore
import ReplayKit
import UIKit

nonisolated final class ScreenStreamer : @unchecked Sendable {
    static let shared: ScreenStreamer = ScreenStreamer()

    /// Called on a private queue with both screens, already cropped and scaled.
    nonisolated(unsafe) var onFrame: (@Sendable (UIImage, UIImage) -> Void)? = nil

    /// Regions of the screen to stream, in points, relative to `referenceSize`.
    /// Kept up to date by the emulation controller that owns the screens.
    nonisolated(unsafe) var cropRects: (top: CGRect, bottom: CGRect)? = nil
    nonisolated(unsafe) var referenceSize: CGSize = .zero

    private let context: CIContext = CIContext(options: [.cacheIntermediates: false])
    private let lock: NSLock = NSLock()
    private var isRunning: Bool = false
    private var lastFrameAt: CFTimeInterval = 0

    /// Upper bound for the longest edge of a streamed screen, in pixels.
    private let maximumDimension: CGFloat = 1024

    private nonisolated init() {}

    var isAvailable: Bool {
        RPScreenRecorder.shared().isAvailable
    }

    var hasFrames: Bool {
        lock.lock()
        defer {
            lock.unlock()
        }
        return isRunning
    }

    /// - Parameter framesPerSecond: capture budget, the link throttles further.
    func start(framesPerSecond: Double = 15.0) {
        lock.lock()
        let shouldStart: Bool = !isRunning && RPScreenRecorder.shared().isAvailable
        if shouldStart {
            isRunning = true
            lastFrameAt = 0
        }
        lock.unlock()

        guard shouldStart else {
            return
        }

        let interval: CFTimeInterval = 1.0 / max(framesPerSecond, 1.0)
        let recorder: RPScreenRecorder = RPScreenRecorder.shared()
        recorder.isMicrophoneEnabled = false

        recorder.startCapture { [weak self] sampleBuffer, sampleType, error in
            guard let self, error == nil, sampleType == .video else {
                return
            }

            let now: CFTimeInterval = CACurrentMediaTime()
            self.lock.lock()
            let isDue: Bool = self.isRunning && now - self.lastFrameAt >= interval
            if isDue {
                self.lastFrameAt = now
            }
            self.lock.unlock()

            guard isDue, let pixelBuffer: CVPixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                return
            }

            self.render(pixelBuffer)
        } completionHandler: { error in
            if let error {
                print(#file, #function, #line, error, error.localizedDescription)
            }
        }
    }

    func stop() {
        lock.lock()
        let wasRunning: Bool = isRunning
        isRunning = false
        lock.unlock()

        guard wasRunning else {
            return
        }

        RPScreenRecorder.shared().stopCapture { error in
            if let error {
                print(#file, #function, #line, error, error.localizedDescription)
            }
        }
    }

    // MARK: Rendering

    private nonisolated func render(_ pixelBuffer: CVPixelBuffer) {
        guard let cropRects else {
            return
        }

        var source: CIImage = CIImage(cvPixelBuffer: pixelBuffer)
        let sourceSize: CGSize = source.extent.size
        guard sourceSize.width > 1.0, sourceSize.height > 1.0 else {
            return
        }

        // ReplayKit hands frames over in the display's orientation; rotate them
        // back when the app is landscape and the buffer is portrait (or vice versa).
        let referenceSize: CGSize = self.referenceSize
        if referenceSize.width > 0, referenceSize.height > 0 {
            let sourceIsLandscape: Bool = sourceSize.width > sourceSize.height
            let referenceIsLandscape: Bool = referenceSize.width > referenceSize.height
            if sourceIsLandscape != referenceIsLandscape {
                source = source.oriented(referenceIsLandscape ? .right : .left)
            }
        }

        guard let top: UIImage = cropped(from: source, to: cropRects.top),
              let bottom: UIImage = cropped(from: source, to: cropRects.bottom) else {
            return
        }

        deliver(top: top, bottom: bottom)
    }

    /// Crops `image` to a rectangle expressed in points, converts it to pixels
    /// (CoreImage's origin is bottom left, UIKit's is top left) and renders it.
    private nonisolated func cropped(from image: CIImage, to rect: CGRect) -> UIImage? {
        let referenceSize: CGSize = self.referenceSize
        guard referenceSize.width > 0, referenceSize.height > 0 else {
            return nil
        }

        let scaleX: CGFloat = image.extent.width / referenceSize.width
        let scaleY: CGFloat = image.extent.height / referenceSize.height
        guard scaleX > 0, scaleY > 0 else {
            return nil
        }

        let pixelRect: CGRect = CGRect(x: rect.origin.x * scaleX,
                                       y: image.extent.height - (rect.origin.y + rect.height) * scaleY,
                                       width: rect.width * scaleX,
                                       height: rect.height * scaleY)
        guard pixelRect.width > 1.0, pixelRect.height > 1.0 else {
            return nil
        }

        var result: CIImage = image.cropped(to: pixelRect.integral)
        let extent: CGRect = result.extent
        guard extent.width > 1.0, extent.height > 1.0 else {
            return nil
        }

        let scale: CGFloat = min(1.0, maximumDimension / max(extent.width, extent.height))
        if scale < 1.0 {
            result = result.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }

        guard let cgImage: CGImage = context.createCGImage(result, from: result.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    // MARK: Delivery

    private nonisolated func deliver(top: UIImage, bottom: UIImage) {
        onFrame?(top, bottom)
    }
}
