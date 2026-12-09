import XCTest
@testable import Tunerfenster

final class SubtitlePreferenceTests: XCTestCase {
    let tracks = [
        PlaybackTrack(id: -1, name: "Disable"),
        PlaybackTrack(id: 1, name: "English", language: "eng"),
        PlaybackTrack(id: 2, name: "Teletext - [German]", language: "ger", isTeletext: true),
        PlaybackTrack(id: 3, name: "DVB subtitles - [German]"),
        PlaybackTrack(id: 4, name: "Alternate", language: "fre")
    ]

    func testUsesMediaLanguageOrLabelAndSkipsTeletextPages() {
        func target(_ language: String) -> Int32? {
            SubtitlePreference.target(tracks: tracks, manual: nil, manualID: nil, language: language)
        }
        XCTAssertEqual(target("de"), 3)
        XCTAssertEqual(target("fr"), 4)
        XCTAssertEqual(target("en"), 1)
        XCTAssertEqual(target("da"), -1)
        let pages = [PlaybackTrack(id: 9, name: "Teletext subtitles - [Danish]", language: "dan", isTeletext: true)]
        XCTAssertEqual(SubtitlePreference.target(tracks: pages, manual: nil, manualID: nil, language: "da"), 9)
        XCTAssertNil(target(""))
        XCTAssertEqual(PlaybackTrackLabels.languageCodes("dut,deu,gsw"), ["nl", "de", "gsw"])
        XCTAssertTrue(PlaybackTrackLabels.languageCodes("und,mul,zzz").isEmpty)
    }

    func testManualChoiceWinsIncludingOffAndMissingOrLateTracks() {
        func target(_ manual: String?, _ items: [PlaybackTrack], id: Int32? = nil) -> Int32? {
            SubtitlePreference.target(tracks: items, manual: manual, manualID: id, language: "en")
        }
        XCTAssertEqual(target("__off__", tracks), -1)
        XCTAssertEqual(target("Alternate", Array(tracks.dropLast())), -1)
        XCTAssertEqual(target("Alternate", tracks), 4)
        XCTAssertEqual(target("Alternate", tracks + [.init(id: 7, name: "Alternate")], id: 7), 7)
        XCTAssertEqual(target(SubtitlePreference.followSettings, tracks), 1)
        XCTAssertEqual(target(nil, []), -1)
        XCTAssertEqual(target(nil, tracks), 1)
    }

    func testSeparateChoicesForChannelsRecordingsAndAccounts() {
        let channel = SubtitleSource.channel(server: "tv\nalice", id: "1").preferenceKey
        XCTAssertNotNil(channel)
        XCTAssertNotEqual(channel, SubtitleSource.channel(server: "tv\nalice", id: "2").preferenceKey)
        XCTAssertNotEqual(channel, SubtitleSource.recording(server: "tv\nalice", id: "1").preferenceKey)
        XCTAssertNotEqual(channel, SubtitleSource.channel(server: "tv\nbob", id: "1").preferenceKey)
    }
}
