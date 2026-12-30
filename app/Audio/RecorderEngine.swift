import AVFoundation
import Combine

/// Mic-only AAC recorder. No system audio. No background capture.
@MainActor
final class RecorderEngine: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var elapsed: TimeInterval = 0
    @Published var level: Float = 0
    @Published var permissionGranted = false
    @Published var lastError: String?
    @Published var activeRecordingID: String?

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var destination: URL?

    func requestPermission() async -> Bool {
        if permissionGranted { return true }
        let granted = await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { ok in
                Task { @MainActor in
                    self.permissionGranted = ok
                    cont.resume(returning: ok)
                }
            }
        }
        permissionGranted = granted
        return granted
    }

    /// Silent status sync. Does not prompt.
    func syncPermission() {
        permissionGranted = AVAudioApplication.shared.recordPermission == .granted
    }

    func start(to url: URL) -> Bool {
        lastError = nil
        if isRecording {
            _ = stop()
        }
        destination = url
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
                AVEncoderBitRateKey: 128_000,
            ]
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            guard rec.record() else {
                lastError = "AVAudioRecorder.record() returned false"
                isRecording = false
                recorder = nil
                return false
            }
            recorder = rec
            isRecording = true
            elapsed = 0
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.tick()
                }
            }
            return true
        } catch {
            lastError = error.localizedDescription
            isRecording = false
            recorder = nil
            timer?.invalidate()
            timer = nil
            return false
        }
    }

    private func tick() {
        guard let rec = recorder, isRecording else { return }
        rec.updateMeters()
        level = rec.averagePower(forChannel: 0)
        elapsed = rec.currentTime
    }

    func stop() -> (url: URL, duration: TimeInterval)? {
        timer?.invalidate()
        timer = nil
        guard let rec = recorder, let url = destination else {
            isRecording = false
            return nil
        }
        let duration = rec.currentTime
        rec.stop()
        recorder = nil
        isRecording = false
        level = 0
        return (url, duration)
    }

    func cancel() {
        stop()
        if let url = destination {
            try? FileManager.default.removeItem(at: url)
        }
        destination = nil
    }
}

/// Simple playback with progress. No audio effects.
@MainActor
final class PlayerEngine: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isPlaying = false
    @Published var progress: Double = 0
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?

    func toggle(url: URL) {
        if isPlaying {
            pause()
            return
        }
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.prepareToPlay()
            p.play()
            player = p
            duration = p.duration
            isPlaying = true
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let p = self.player else { return }
                    self.currentTime = p.currentTime
                    self.progress = p.duration > 0 ? p.currentTime / p.duration : 0
                }
            }
        } catch {
            isPlaying = false
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    func stopAndReset() {
        player?.stop()
        player = nil
        isPlaying = false
        progress = 0
        currentTime = 0
        timer?.invalidate()
        timer = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.progress = 1
            self.currentTime = self.duration
            self.timer?.invalidate()
            self.timer = nil
        }
    }
}
