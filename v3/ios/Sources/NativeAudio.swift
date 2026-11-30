import SwiftUI
import AVFoundation

enum AudioFiles {
    /// Generated folder is a blue Xcode folder reference. Reject malformed,
    /// absolute or remote paths; never fetch or synthesize missing audio.
    static func referenceURL(for path: String, bundle: Bundle = .main) -> URL? {
        guard path.hasPrefix("generated/audio/"), !path.contains(".."),
              let clean = path.removingPercentEncoding,
              !clean.split(separator: "/").contains(where: { $0 == ".." }) else {
            return nil
        }
        let relative = String(clean.dropFirst("generated/".count))
        let resource = bundle.bundleURL.appendingPathComponent("generated", isDirectory: true)
            .appendingPathComponent(relative)
        guard FileManager.default.fileExists(atPath: resource.path) else { return nil }
        return resource
    }
}

/// The recorder may report a manual and automatic stop for the same take.
/// Accept only the first terminal callback for the current generation.
struct NativeRecordingCompletionGate {
    private var generation: UUID?
    private var accepted = false

    mutating func reset(to generation: UUID) {
        self.generation = generation
        accepted = false
    }

    mutating func accept(_ candidate: UUID) -> Bool {
        guard generation == candidate, !accepted else { return false }
        accepted = true
        return true
    }
}

/// MainActor owns UI state only; blocking AVAudioSession and audio hardware
/// calls live exclusively in NativeAudioEngine's private serial queue.
@MainActor final class NativeAudio: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isStarting = false
    @Published private(set) var isPreparingRecording = false
    @Published private(set) var hasRecording = false
    @Published private(set) var usableRecording = false
    @Published private(set) var takeGeneration = UUID()
    @Published var message: String?
    private(set) var recordingStopUptime: TimeInterval?
    private var preparedPCM: [Int16]?

    /// In-memory only, bound to the currently usable microphone take.
    var preparedRecordingSamples: [Int16]? {
        recordingURL == nil ? nil : preparedPCM
    }

    var recordingURL: URL? {
        hasRecording && usableRecording && !isRecording && !isStarting ? takeURL : nil
    }

    private let engine = NativeAudioEngine()
    private var qualityTask: Task<Void, Never>?
    private var completionGate = NativeRecordingCompletionGate()
    private var playbackGeneration = UUID()
    // Every screen owns its own private take: leaving one lesson cannot
    // silently delete or replay another lesson's microphone file.
    private let takeURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("path-to-polish-\(UUID().uuidString).m4a")

    deinit {
        engine.discard(file: takeURL)
    }

    func playFile(_ path: String, rate: Float = 1) {
        guard let file = AudioFiles.referenceURL(for: path) else {
            message = "The original Polish recording is unavailable."
            return
        }
        play(file, rate: rate)
    }

    func playReference(_ item: LessonItem) {
        playReference(item, rate: 1)
    }

    func playReference(_ item: LessonItem, rate: Float, onStarted: ((Bool) -> Void)? = nil) {
        guard let path = item.audio, let file = AudioFiles.referenceURL(for: path) else {
            message = "This lesson has no reference recording."
            onStarted?(false)
            return
        }
        play(file, rate: rate, onStarted: onStarted)
    }

    func playRecording() {
        guard hasRecording && !isRecording && !isStarting else { return }
        play(takeURL, rate: 1)
    }

    private func play(_ file: URL, rate: Float, onStarted: ((Bool) -> Void)? = nil) {
        guard !isRecording && !isStarting && !isPreparingRecording else { onStarted?(false); return }
        playbackGeneration = UUID()
        let expected = playbackGeneration
        message = nil
        engine.play(file, rate: rate) { [weak self] success in
            guard let self, self.playbackGeneration == expected else { return }
            self.message = success ? nil :
                "Audio could not play. Check your output device and try again."
            onStarted?(success)
        }
    }

    func requestRecord() {
        guard !isRecording && !isStarting && !isPreparingRecording else { return }
        // Cancel old playback feedback and prevent a double-tap while iOS
        // presents the microphone permission dialog or prepares hardware.
        playbackGeneration = UUID()
        isStarting = true
        isRecording = false
        hasRecording = false
        usableRecording = false
        message = nil
        qualityTask?.cancel()
        qualityTask = nil
        recordingStopUptime = nil
        preparedPCM = nil
        takeGeneration = UUID()
        let expected = takeGeneration
        completionGate.reset(to: expected)
        engine.discard(file: takeURL)

        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self, self.takeGeneration == expected else { return }
                guard granted else {
                    self.isStarting = false
                    self.message = "Microphone access is off. Enable it in Settings to practise speaking."
                    return
                }
                self.engine.startRecording(to: self.takeURL,
                    started: { [weak self] success in
                        guard let self, self.takeGeneration == expected else { return }
                        self.isStarting = false
                        self.isRecording = success
                        self.message = success ? nil :
                            "Recording could not start. Check microphone access and try again."
                    },
                    stoppedAutomatically: { [weak self] success in
                        guard let self, self.takeGeneration == expected else { return }
                        self.recordingFinished(success, generation: expected)
                    })
            }
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        recordingStopUptime = ProcessInfo.processInfo.systemUptime
        isRecording = false
        isPreparingRecording = true
        let expected = takeGeneration
        engine.stopRecording(file: takeURL) { [weak self] success in
            guard let self, self.takeGeneration == expected else { return }
            self.recordingFinished(success, generation: expected)
        }
    }

    private func recordingFinished(_ success: Bool, generation: UUID) {
        guard completionGate.accept(generation) else { return }
        // Automatic-stop callback is the earliest observable timestamp here.
        if recordingStopUptime == nil {
            recordingStopUptime = ProcessInfo.processInfo.systemUptime
        }
        isStarting = false
        isRecording = false
        hasRecording = success
        isPreparingRecording = success
        if success {
            inspectRecording()
        } else {
            message = "No usable recording was captured. Please try again."
        }
    }

    private func inspectRecording() {
        qualityTask?.cancel()
        preparedPCM = nil
        usableRecording = false
        let expectedGeneration = takeGeneration
        let file = takeURL
        qualityTask = Task { @MainActor [weak self] in
            let prepared = await Task.detached(priority: .userInitiated) { () -> (samples: [Int16]?, failure: String?) in
                do {
                    return (try PronunciationWave.preparedSamples(fromRecording: file), nil)
                } catch {
                    return (nil, (error as? LocalizedError)?.errorDescription
                        ?? PronunciationAudioError.unavailable.errorDescription)
                }
            }.value
            guard let self, !Task.isCancelled,
                  self.takeGeneration == expectedGeneration else { return }
            self.preparedPCM = prepared.samples
            self.usableRecording = prepared.samples != nil && prepared.failure == nil
            self.message = prepared.failure
            self.isPreparingRecording = false
            self.qualityTask = nil
        }
    }

    func discard() {
        playbackGeneration = UUID()
        recordingStopUptime = nil
        preparedPCM = nil
        takeGeneration = UUID()
        completionGate.reset(to: takeGeneration)
        qualityTask?.cancel()
        qualityTask = nil
        isRecording = false
        isStarting = false
        isPreparingRecording = false
        hasRecording = false
        usableRecording = false
        message = nil
        engine.discard(file: takeURL)
    }
}
