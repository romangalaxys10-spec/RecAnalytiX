import Foundation
import ScreenCaptureKit
import AVFoundation
import CoreMedia
import CoreGraphics

/// Optional system-audio capture (Zoom/Teams remote). No video. No silent grant.
/// Writes a second m4a next to the mic file.
@MainActor
final class SystemAudioRecorder: NSObject, ObservableObject {
    @Published var isCapturing = false
    @Published var lastError: String?

    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var sessionStarted = false
    private var stopping = false
    private let queue = DispatchQueue(label: "recanalyx.system-audio")

    /// True if Screen Recording is likely already granted. Conservative: this SDK
    /// does not expose CGPreflightScreenRecordingAccess, so we report unknown/false
    /// and let start() trigger the real TCC prompt.
    static func preflightGranted() -> Bool {
        false
    }

    /// SCShareableContent in start() triggers the TCC prompt on macOS 14+.
    static func requestAccess() async -> Bool {
        true
    }

    func start(to url: URL) async -> Bool {
        lastError = nil
        stopping = false
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard !stopping else { return false }
            guard let display = content.displays.first else {
                lastError = "No display found for system audio stream."
                return false
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48_000
            config.queueDepth = 8
            config.channelCount = 2
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

            let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000.0,
                AVNumberOfChannelsKey: 2,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
                AVEncoderBitRateKey: 160_000,
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            writer.add(input)
            input.expectsMediaDataInRealTime = true
            self.writer = writer
            self.input = input
            self.sessionStarted = false
            guard writer.startWriting() else {
                lastError = writer.error?.localizedDescription ?? "AVAssetWriter failed to start"
                writer.cancelWriting()
                self.writer = nil
                self.input = nil
                return false
            }

            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try await stream.startCapture()
            if stopping {
                try? await stream.stopCapture()
                input.markAsFinished()
                writer.finishWriting {}
                return false
            }
            self.stream = stream
            isCapturing = true
            return true
        } catch {
            lastError = error.localizedDescription
            writer?.cancelWriting()
            self.writer = nil
            self.input = nil
            self.stream = nil
            isCapturing = false
            return false
        }
    }

    func stop() {
        guard isCapturing || stream != nil else { return }
        stopping = true
        isCapturing = false
        let stream = self.stream
        let input = self.input
        let writer = self.writer
        self.stream = nil
        self.input = nil
        self.writer = nil
        Task {
            try? await stream?.stopCapture()
        }
        input?.markAsFinished()
        writer?.finishWriting {
            // m4a finalized
        }
    }
}

extension SystemAudioRecorder: SCStreamDelegate, SCStreamOutput {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }
        Task { @MainActor in
            guard self.isCapturing, !self.stopping,
                  let input = self.input, let writer = self.writer else { return }
            if writer.status == .failed {
                self.lastError = writer.error?.localizedDescription ?? "writer failed"
                return
            }
            if writer.status == .unknown {
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                writer.startSession(atSourceTime: pts)
                self.sessionStarted = true
            }
            if input.isReadyForMoreMediaData {
                if !input.append(sampleBuffer) {
                    self.lastError = writer.error?.localizedDescription ?? "append failed"
                }
            }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            self.lastError = error.localizedDescription
            self.isCapturing = false
            self.stopping = true
        }
    }
}
