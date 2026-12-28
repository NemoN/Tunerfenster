import XCTest
@testable import Tunerfenster

final class PlaybackTrackLabelsTests: XCTestCase {
    func testObservedBroadcastLanguageCodesInBothLanguages() {
        // TV5 Monde subtitles and BBC News / France 24 stream metadata.
        let cases: [(String, String, String)] = [
            ("dut", "Niederländisch", "Dutch"),
            ("spa", "Spanisch", "Spanish"),
            ("rum", "Rumänisch", "Romanian"),
            ("fre", "Französisch", "French"),
            ("eng,eng", "Englisch", "English"),
            ("Romanian", "Rumänisch", "Romanian"),
            ("Dutch", "Niederländisch", "Dutch")
        ]
        for (raw, german, english) in cases {
            let subtitle = PlaybackTrack(id: 1, name: "DVB subtitles - [\(raw)]")
            let audio = PlaybackTrack(id: 2, name: "Track 1 - [\(raw)]")
            XCTAssertEqual(PlaybackTrackLabels.title(subtitle, subtitles: true, language: .german), "\(german) [ Untertitel ]")
            XCTAssertEqual(PlaybackTrackLabels.title(subtitle, subtitles: true, language: .english), "\(english) [ Subtitles ]")
            XCTAssertEqual(PlaybackTrackLabels.title(audio, subtitles: false, language: .german), german)
            XCTAssertEqual(PlaybackTrackLabels.title(audio, subtitles: false, language: .english), english)
        }
    }
    func testAdditionalLanguagesAndMultipleCodes() {
        for (raw, expected) in [("Polish", "Polnisch"), ("swe", "Schwedisch"), ("por", "Portugiesisch"), ("deu,deu", "Deutsch"), ("fra,deu", "Französisch, Deutsch")] {
            let track = PlaybackTrack(id: 1, name: "DVB subtitles - [\(raw)]")
            XCTAssertEqual(PlaybackTrackLabels.title(track, subtitles: true, language: .german), "\(expected) [ Untertitel ]")
        }
        let unknown = PlaybackTrack(id: 2, name: "DVB subtitles - [zzz]")
        XCTAssertEqual(PlaybackTrackLabels.title(unknown, subtitles: true, language: .german), unknown.name)
        let partlyUnknown = PlaybackTrack(id: 3, name: "DVB subtitles - [deu,zzz]")
        XCTAssertEqual(PlaybackTrackLabels.title(partlyUnknown, subtitles: true, language: .english), partlyUnknown.name)
    }
    func testArteAudioAndDanishSubtitles() {
        let audio = PlaybackTrack(id: 1, name: "Audio description for the visually impaired - [mis]")
        let subtitles = PlaybackTrack(id: 2, name: "DVB subtitles - [Danish]")
        XCTAssertEqual(PlaybackTrackLabels.title(audio, subtitles: false, language: .german), "Sprache nicht angegeben [ Audiodeskription ]")
        XCTAssertEqual(PlaybackTrackLabels.title(audio, subtitles: false, language: .english), "Language not specified [ Audio description ]")
        XCTAssertEqual(PlaybackTrackLabels.title(subtitles, subtitles: true, language: .german), "Dänisch [ Untertitel ]")
        XCTAssertEqual(PlaybackTrackLabels.title(subtitles, subtitles: true, language: .english), "Danish [ Subtitles ]")
    }
    func testAudioLabelsInBothLanguages() {
        let tracks = [PlaybackTrack(id: -1, name: "Disable"), PlaybackTrack(id: 1, name: "Track 1 - [German]"), PlaybackTrack(id: 2, name: "Track 4 - [German]"), PlaybackTrack(id: 3, name: "Audio description for the visually impaired - [German]"), PlaybackTrack(id: 4, name: "Clean audio for the hearing impaired - [mul]")]
        let de = PlaybackTrackLabels.titles(tracks, subtitles: false, language: .german)
        XCTAssertEqual(de[-1], "Aus")
        XCTAssertEqual(de[1], "Deutsch")
        XCTAssertEqual(de[2], "Deutsch [ Spur 2 ]")
        XCTAssertEqual(de[3], "Deutsch [ Audiodeskription ]")
        XCTAssertEqual(de[4], "Mehrsprachig [ Verbesserte Sprachverständlichkeit ]")
        let en = PlaybackTrackLabels.titles(tracks, subtitles: false, language: .english)
        XCTAssertEqual(en[1], "German")
        XCTAssertEqual(en[2], "German [ Track 2 ]")
        XCTAssertEqual(en[3], "German [ Audio description ]")
        XCTAssertEqual(en[4], "Multilingual [ Clear audio ]")
    }

    func testSubtitlesAndUnknownLabelsKeepInformation() {
        let tracks = [PlaybackTrack(id: 1, name: "DVB subtitles: hearing impaired - [German]"), PlaybackTrack(id: 2, name: "Teletext - [German]"), PlaybackTrack(id: 3, name: "Director commentary - [German]"), PlaybackTrack(id: 4, name: "Track 1 - [unknown]")]
        let de = PlaybackTrackLabels.titles(tracks, subtitles: true, language: .german)
        XCTAssertEqual(de[1], "Deutsch [ Untertitel für Hörgeschädigte ]")
        XCTAssertEqual(de[2], "Deutsch [ Videotext ]")
        XCTAssertEqual(de[3], tracks[2].name)
        XCTAssertEqual(de[4], tracks[3].name)
        let en = PlaybackTrackLabels.titles(tracks, subtitles: true, language: .english)
        XCTAssertEqual(en[1], "German [ Subtitles for the hearing impaired ]")
        XCTAssertEqual(en[2], "German [ Teletext ]")
    }

    func testPlayerMenuSeparatesSubtitleLanguageFromTeletextVariant() {
        let tracks = [
            PlaybackTrack(id: -1, name: "Off"),
            PlaybackTrack(id: 1, name: "Teletext - [German]"),
            PlaybackTrack(id: 2, name: "Teletext subtitles: hearing impaired - [German]"),
            PlaybackTrack(id: 3, name: "Teletext subtitles: hearing impaired - [German]"),
            PlaybackTrack(id: 4, name: "Local captions - [German]")
        ]
        let de = PlaybackTrackLabels.labels(tracks, subtitles: true, language: .german)
        XCTAssertEqual(de[-1], .init(title: "Aus"))
        XCTAssertEqual(de[1], .init(title: "Deutsch", detail: "Videotext"))
        XCTAssertEqual(de[2], .init(title: "Deutsch", detail: "Videotext für Hörgeschädigte"))
        XCTAssertEqual(de[3]?.detail, "Videotext für Hörgeschädigte · Spur 2")
        XCTAssertEqual(de[4]?.title, tracks[4].name)
        XCTAssertNil(de[4]?.detail)
        let en = PlaybackTrackLabels.labels(tracks, subtitles: true, language: .english)
        XCTAssertEqual(en[2], .init(title: "German", detail: "Teletext for the hearing impaired"))
        XCTAssertEqual(en[2]?.fullTitle, "German [ Teletext for the hearing impaired ]")
    }
}
