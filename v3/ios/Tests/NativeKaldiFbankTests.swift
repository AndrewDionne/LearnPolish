import XCTest
@testable import PathToPolish

final class NativeKaldiFbankTests: XCTestCase {
    func testMatchesIndependentKaldiGolden() throws {
        // torchaudio 2.10 CPU, Kaldi 80-bin fbank, 16 kHz, 25/10 ms,
        // dither=0, default Povey, PCM16 amplitude, no mean subtraction.
        let samples = (0..<16000).map { Int16(($0 * 7919 % 50001) - 25000) }
        let result = try XCTUnwrap(NativeKaldiFbank.features(pcm16: samples))
        XCTAssertEqual(result.count, 98)
        XCTAssertTrue(result.allSatisfy { $0.count == 80 })
        let columns = [0,5,19,39,59,79]
        let rows = [0,15,97]
        let golden = [
            [11.971924781799316,16.881460189819336,19.459625244140625,24.087186813354492,22.904085159301758,27.747270584106445],
            [13.623603820800781,16.74464225769043,19.30449867248535,24.039871215820312,22.840452194213867,27.738948822021484],
            [12.225569725036621,16.79172134399414,19.37923240661621,24.0618953704834,22.8690185546875,27.74283790588379]
        ]
        for (i, row) in rows.enumerated() {
            for (j, column) in columns.enumerated() {
                XCTAssertEqual(result[row][column], golden[i][j], accuracy: 0.005)
            }
        }
    }

    func testFrameBoundsAndSilenceFloor() throws {
        XCTAssertNil(NativeKaldiFbank.features(pcm16: []))
        XCTAssertNil(NativeKaldiFbank.features(pcm16: Array(repeating: 0, count: 399)))
        XCTAssertNil(NativeKaldiFbank.features(pcm16: Array(repeating: 0, count: 160001)))
        let silent = try XCTUnwrap(NativeKaldiFbank.features(pcm16: Array(repeating: 0, count: 560)))
        XCTAssertEqual(silent.count, 2)
        XCTAssertTrue(silent.flatMap { $0 }.allSatisfy { abs($0 - log(Double(Float.ulpOfOne))) < 1e-9 })
    }

    func testUtteranceMeanNormalization() throws {
        let rows = [Array(repeating: 1.0, count: 80), Array(repeating: 5.0, count: 80)]
        let normalized = try XCTUnwrap(NativeKaldiFbank.utteranceMeanNormalized(rows))
        XCTAssertEqual(normalized[0], Array(repeating: -2.0, count: 80))
        XCTAssertEqual(normalized[1], Array(repeating: 2.0, count: 80))
        XCTAssertNil(NativeKaldiFbank.utteranceMeanNormalized([]))
        XCTAssertNil(NativeKaldiFbank.utteranceMeanNormalized([[1.0]]))
        XCTAssertNil(NativeKaldiFbank.utteranceMeanNormalized([Array(repeating: .nan, count: 80)]))
    }
}
