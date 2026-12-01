import Foundation
import CoreML

/// Experimental local model boundary. No network, model download, audio
/// persistence, automatic activation or learner grading. Model output IDs
/// remain unlabelled until their exact original tokenizer is established.
enum NativeAcousticEncoderError: LocalizedError {
    case incompatibleModel, incompatibleInput, incompatibleOutput

    var errorDescription: String? {
        switch self {
        case .incompatibleModel: return "The acoustic research model is not the expected local candidate."
        case .incompatibleInput: return "The recording is outside the acoustic research model's supported range."
        case .incompatibleOutput: return "The acoustic model returned invalid evidence."
        }
    }
}

struct NativeAcousticFrameEvidence: Equatable {
    let logProbabilities: [[Double]]
    let frontendMilliseconds: Double
    let inferenceMilliseconds: Double
}

/// Actor-owned single cached model; blocking feature extraction and inference
/// do not execute on the main actor. Explicit compiled local file only.
/// This is deliberately not selected by the learner-facing scorer.
actor NativeAcousticEncoder {
    static let revision = "1d423046de603e89d7b16a8bc98f2721510f0f5c"
    static let sourceRevision = "1b77bc21f7a5faac5e47f6bc4445f23ebf0e0633"
    static let weightsSHA256 = "dbfbdfa7c15cae04acd9151da7ddee28774c0578a54f4c0cf35989b46e16e2a8"
    static let classes = 37
    static let frontendID = "raw_fbank_research_only"

    private let model: MLModel

    init(compiledModelURL: URL, computeUnits: MLComputeUnits = .all) throws {
        guard compiledModelURL.isFileURL,
              compiledModelURL.pathExtension == "mlmodelc" else {
            throw NativeAcousticEncoderError.incompatibleModel
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        let loaded = try MLModel(contentsOf: compiledModelURL, configuration: configuration)
        let description = loaded.modelDescription
        guard let metadata = description.metadata[.creatorDefinedKey] as? [String: String],
              Self.accepts(metadata: metadata),
              description.inputDescriptionsByName.count == 1,
              description.outputDescriptionsByName.count == 1,
              description.inputDescriptionsByName["features"]?.type == .multiArray,
              description.outputDescriptionsByName["log_probabilities"]?.type == .multiArray else {
            throw NativeAcousticEncoderError.incompatibleModel
        }
        model = loaded
    }

    nonisolated static func accepts(metadata: [String: String]) -> Bool {
        metadata["adapter_status"] == nil &&
        metadata["representation"] != "w23_hidden_frame_adapter" &&
        metadata["model_revision"] == revision &&
        metadata["cat_revision"] == sourceRevision &&
        metadata["weights_sha256"] == weightsSHA256 &&
        metadata["frontend"] == "raw_fbank_research_only" &&
        metadata["tokenizer_verified"] == "false" &&
        metadata["learner_grade"] == "disabled"
    }

    func evaluate(pcm16: [Int16]) throws -> NativeAcousticFrameEvidence {
        try Task.checkCancellation()
        let start = ProcessInfo.processInfo.systemUptime
        guard let features = NativeKaldiFbank.features(pcm16: pcm16),
              (8...998).contains(features.count) else {
            throw NativeAcousticEncoderError.incompatibleInput
        }
        let input = try MLMultiArray(shape: [1, NSNumber(value: features.count), 80], dataType: .float32)
        for (t, row) in features.enumerated() {
            for (f, value) in row.enumerated() {
                input[[0, NSNumber(value: t), NSNumber(value: f)]] = NSNumber(value: Float(value))
            }
        }
        try Task.checkCancellation()
        let prepared = ProcessInfo.processInfo.systemUptime
        let provider = try MLDictionaryFeatureProvider(dictionary: ["features": MLFeatureValue(multiArray: input)])
        let prediction = try model.prediction(from: provider)
        let inferred = ProcessInfo.processInfo.systemUptime
        try Task.checkCancellation()
        guard let output = prediction.featureValue(for: "log_probabilities")?.multiArrayValue,
              let matrix = Self.validatedMatrix(output, inputFrames: features.count) else {
            throw NativeAcousticEncoderError.incompatibleOutput
        }
        return NativeAcousticFrameEvidence(logProbabilities: matrix,
            frontendMilliseconds: (prepared - start) * 1000,
            inferenceMilliseconds: (inferred - prepared) * 1000)
    }

    /// Research-only reference preparation. The caller may retain the
    /// compact representation of original reference audio in memory, not
    /// learner audio or class vectors. No implicit network/cache/persistence.
    func prepareReference(pcm16: [Int16]) throws -> NativePosteriorReference {
        let evidence = try evaluate(pcm16: pcm16)
        guard let reference = NativePosteriorReference(modelRevision: Self.revision,
            frontendID: Self.frontendID, logProbabilities: evidence.logProbabilities),
            reference.speechFrameCount > 0 else {
            throw NativeAcousticEncoderError.incompatibleOutput
        }
        return reference
    }

    struct ReferenceComparison: Sendable {
        let distance: Double?
        let frontendMilliseconds: Double
        let inferenceMilliseconds: Double
        let comparisonMilliseconds: Double
    }

    /// Does not expose a learned score; an absent/mismatched reference or
    /// all-blank take remains ungraded. The take vectors are not retained.
    func compare(pcm16: [Int16], with reference: NativePosteriorReference) throws -> ReferenceComparison {
        guard reference.modelRevision == Self.revision,
              reference.frontendID == Self.frontendID,
              reference.classCount == Self.classes, reference.blank == 0 else {
            throw NativeAcousticEncoderError.incompatibleModel
        }
        let evidence = try evaluate(pcm16: pcm16)
        let started = ProcessInfo.processInfo.systemUptime
        let take = NativePosteriorReference(modelRevision: Self.revision,
            frontendID: Self.frontendID, logProbabilities: evidence.logProbabilities)
        let distance = take?.distance(to: reference)
        try Task.checkCancellation()
        return .init(distance: distance, frontendMilliseconds: evidence.frontendMilliseconds,
                     inferenceMilliseconds: evidence.inferenceMilliseconds,
                     comparisonMilliseconds: (ProcessInfo.processInfo.systemUptime-started)*1000)
    }

    /// Multiarray subscripting respects non-contiguous strides. No assumption
    /// of row-major physical storage, no silent transposition or truncation.
    nonisolated static func validatedMatrix(_ array: MLMultiArray,
                                            inputFrames: Int, classes: Int = NativeAcousticEncoder.classes) -> [[Double]]? {
        guard (8...998).contains(inputFrames), (3...128).contains(classes) else { return nil }
        let expectedFrames = (inputFrames + 3) / 4
        guard array.shape.map(\.intValue) == [1, expectedFrames, classes] else { return nil }
        var result: [[Double]] = []
        result.reserveCapacity(expectedFrames)
        for t in 0..<expectedFrames {
            var row: [Double] = []
            row.reserveCapacity(classes)
            for c in 0..<classes {
                let value = array[[0, NSNumber(value: t), NSNumber(value: c)]].doubleValue
                guard value.isFinite, value <= 0.0001 else { return nil }
                row.append(value)
            }
            guard abs(row.reduce(0.0, { $0 + exp($1) }) - 1.0) <= 0.001 else { return nil }
            result.append(row)
        }
        return result
    }
}
