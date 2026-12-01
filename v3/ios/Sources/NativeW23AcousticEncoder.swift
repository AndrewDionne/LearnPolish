import Foundation
import CoreML

/// A separate identity for the learned W23 adapter, not the unknown original
/// 37-class encoder tokenizer. Never passed to the production scorer.
struct NativeW23AdapterIdentity: Equatable, Sendable {
    static let dictionaryDigest = "dd733a494f686d4902eeea53ddc8660e0059c2962987e3095982911f13a44068"
    let adapterDigest: String
    let phones: [String]
    var classCount: Int { phones.count }

    init?(metadata: [String: String], expectedAdapterDigest: String) {
        guard expectedAdapterDigest.utf8.count == 64,
              expectedAdapterDigest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              metadata["model_revision"] == NativeAcousticEncoder.revision,
              metadata["cat_revision"] == NativeAcousticEncoder.sourceRevision,
              metadata["weights_sha256"] == NativeAcousticEncoder.weightsSHA256,
              metadata["frontend"] == NativeAcousticEncoder.frontendID,
              metadata["tokenizer_verified"] == "false",
              metadata["learner_grade"] == "disabled",
              metadata["adapter_status"] == "W23_HIDDEN_FRAME_DEVELOPMENT_ONLY",
              metadata["representation"] == "w23_hidden_frame_adapter",
              metadata["adapter_sha256"] == expectedAdapterDigest,
              metadata["dictionary_sha256"] == Self.dictionaryDigest,
              metadata["human_error_labels"] == "false",
              metadata["production_enabled"] == "false",
              metadata["blank_id"] == "0",
              let raw = metadata["phone_inventory_json"], raw.utf8.count <= 16_384,
              let inventory = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)),
              (3...128).contains(inventory.count), inventory.first == "",
              metadata["class_count"] == String(inventory.count),
              Set(inventory).count == inventory.count,
              inventory.dropFirst().allSatisfy({ !$0.isEmpty && $0.count <= 24 &&
                  !$0.contains(where: \.isWhitespace) })
        else { return nil }
        adapterDigest = expectedAdapterDigest
        phones = inventory
    }

    /// Exact dictionary tokens only; do not guess from written Polish.
    func ids(for tokens: [String]) -> [Int]? {
        guard (1...80).contains(tokens.count) else { return nil }
        var result: [Int] = []
        for token in tokens {
            guard !token.isEmpty, let id = phones.firstIndex(where: { $0.utf8.elementsEqual(token.utf8) }),
                  id != 0 else { return nil }
            result.append(id)
        }
        return result
    }
}

/// Explicit local development runtime using the same PCM representation as
/// WhisperKit; independent from ordinary learning, no implicit downloads,
/// persistence, grade or publication of frame vectors.
actor NativeW23AcousticEncoder {
    let identity: NativeW23AdapterIdentity
    private let model: MLModel

    init(compiledModelURL: URL, expectedAdapterDigest: String,
         computeUnits: MLComputeUnits = .cpuOnly) throws {
        guard compiledModelURL.isFileURL, compiledModelURL.pathExtension == "mlmodelc" else {
            throw NativeAcousticEncoderError.incompatibleModel
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        let loaded = try MLModel(contentsOf: compiledModelURL, configuration: configuration)
        let description = loaded.modelDescription
        guard let metadata = description.metadata[.creatorDefinedKey] as? [String: String],
              let exact = NativeW23AdapterIdentity(metadata: metadata, expectedAdapterDigest: expectedAdapterDigest),
              description.inputDescriptionsByName.count == 1,
              description.outputDescriptionsByName.count == 1,
              description.inputDescriptionsByName["features"]?.type == .multiArray,
              description.outputDescriptionsByName["log_probabilities"]?.type == .multiArray else {
            throw NativeAcousticEncoderError.incompatibleModel
        }
        identity = exact
        model = loaded
    }

    func evaluate(pcm16: [Int16]) throws -> NativeAcousticFrameEvidence {
        try Task.checkCancellation()
        let started = ProcessInfo.processInfo.systemUptime
        guard let features = NativeKaldiFbank.features(pcm16: pcm16),
              (8...998).contains(features.count) else {
            throw NativeAcousticEncoderError.incompatibleInput
        }
        let input = try MLMultiArray(shape: [1, NSNumber(value: features.count), 80], dataType: .float32)
        for (t,row) in features.enumerated() {
            for (f,value) in row.enumerated() {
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
              let matrix = NativeAcousticEncoder.validatedMatrix(output,
                  inputFrames: features.count, classes: identity.classCount) else {
            throw NativeAcousticEncoderError.incompatibleOutput
        }
        return .init(logProbabilities: matrix, frontendMilliseconds: (prepared-started)*1000,
                     inferenceMilliseconds: (inferred-prepared)*1000)
    }
}
