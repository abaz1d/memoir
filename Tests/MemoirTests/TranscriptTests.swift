import XCTest
@testable import Memoir

final class TranscriptFormatTests: XCTestCase {
    private func transcript(_ segments: [TranscriptSegment]) -> Transcript {
        Transcript(language: "id", engine: "test", created: Date(timeIntervalSince1970: 0), segments: segments)
    }

    func testSRTFormat() {
        let t = transcript([
            TranscriptSegment(start: 0, end: 1.5, text: "Halo"),
            TranscriptSegment(start: 3661.25, end: 3663, text: "Dunia"),
        ])
        XCTAssertEqual(t.srt,
            "1\n00:00:00,000 --> 00:00:01,500\nHalo\n\n2\n01:01:01,250 --> 01:01:03,000\nDunia\n")
    }

    func testVTTFormat() {
        let t = transcript([TranscriptSegment(start: 1, end: 2.25, text: "Halo")])
        XCTAssertEqual(t.vtt, "WEBVTT\n\n00:00:01.000 --> 00:00:02.250\nHalo\n")
    }

    func testZeroDurationCueGetsMinimumLength() {
        let t = transcript([TranscriptSegment(start: 5, end: 5, text: "Pendek")])
        XCTAssertTrue(t.srt.contains("00:00:05,000 --> 00:00:05,200"))
    }

    func testNegativeTimesClampToZero() {
        XCTAssertEqual(Transcript.timestamp(-3, separator: ","), "00:00:00,000")
    }

    func testTextAsFormatDispatch() {
        let t = transcript([TranscriptSegment(start: 0, end: 1, text: "a")])
        XCTAssertEqual(t.text(as: .txt), t.plainText)
        XCTAssertEqual(t.text(as: .srt), t.srt)
        XCTAssertEqual(t.text(as: .vtt), t.vtt)
    }
}

final class SegmentBuilderTests: XCTestCase {
    func testStripsNonSpeechMarkers() {
        XCTAssertEqual(SegmentBuilder.clean("[BLANK_AUDIO]"), "")
        XCTAssertEqual(SegmentBuilder.clean("Halo (musik) semua"), "Halo semua")
    }

    func testDropsPhantomPhrase() {
        var b = SegmentBuilder()
        b.add(start: 0, end: 2, rawText: "Terima kasih telah menonton")
        XCTAssertTrue(b.finish().isEmpty)
    }

    func testKeepsPhantomPhraseInsideLongSentence() {
        var b = SegmentBuilder()
        b.add(start: 0, end: 8, rawText: "Tadi saya bilang kepada tim bahwa terima kasih telah menonton demo kemarin itu sangat berarti sekali")
        XCTAssertEqual(b.finish().count, 1)
    }

    func testDropsHighNoSpeechProbability() {
        var b = SegmentBuilder()
        b.add(start: 0, end: 2, rawText: "Sesuatu", noSpeechProb: 0.9)
        XCTAssertTrue(b.finish().isEmpty)
    }

    func testMergesShortFragmentsWithoutPunctuation() {
        var b = SegmentBuilder()
        b.add(start: 0, end: 1, rawText: "Halo semua")
        b.add(start: 1.2, end: 2, rawText: "apa kabar.")
        let result = b.finish()
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.text, "Halo semua apa kabar.")
    }

    func testDoesNotMergeAfterSentenceEnd() {
        var b = SegmentBuilder()
        b.add(start: 0, end: 1, rawText: "Halo semua.")
        b.add(start: 1.2, end: 2, rawText: "Apa kabar")
        XCTAssertEqual(b.finish().count, 2)
    }

    func testDropsDuplicateAtChunkBoundary() {
        var b = SegmentBuilder()
        b.add(start: 0, end: 2, rawText: "Kita mulai sekarang.")
        b.add(start: 2.5, end: 4, rawText: "kita mulai sekarang.")
        XCTAssertEqual(b.finish().count, 1)
    }
}

final class WhisperPromptTests: XCTestCase {
    func testEmptyVocabularyReturnsBasePrompt() {
        XCTAssertEqual(WhisperModelSpec.prompt(vocabulary: ""), WhisperModelSpec.basePrompt)
        XCTAssertEqual(WhisperModelSpec.prompt(vocabulary: " , ;\n "), WhisperModelSpec.basePrompt)
    }

    func testVocabularyIsNormalisedAndAppended() {
        let prompt = WhisperModelSpec.prompt(vocabulary: "Traspac,\nSvelte, ")
        XCTAssertTrue(prompt.hasPrefix(WhisperModelSpec.basePrompt))
        XCTAssertTrue(prompt.hasSuffix("Nama dan istilah yang sering disebut: Traspac, Svelte."))
    }

    func testVocabularyIsClamped() {
        let prompt = WhisperModelSpec.prompt(vocabulary: String(repeating: "a", count: 1_000))
        let extra = prompt.count - WhisperModelSpec.basePrompt.count
        XCTAssertLessThanOrEqual(extra, WhisperModelSpec.maxVocabularyCharacters + 60)
    }
}
