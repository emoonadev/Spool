import Foundation
import Testing
@testable import KasetiOS

struct YouTubePlaybackOptionsTests {
    @Test("Quality levels read as resolutions")
    func qualityLabels() {
        #expect(YouTubePlaybackOptions.label(forQuality: "hd2160") == "2160p")
        #expect(YouTubePlaybackOptions.label(forQuality: "hd1080") == "1080p")
        #expect(YouTubePlaybackOptions.label(forQuality: "large") == "480p")
        #expect(YouTubePlaybackOptions.label(forQuality: "tiny") == "144p")
        #expect(YouTubePlaybackOptions.label(forQuality: "unknown") == "unknown")
    }

    @Test("A manual and an automatic track of one language are two tracks")
    func captionTrackIdentity() {
        let manual = YouTubeCaptionTrack(languageCode: "en", name: "English", isAutomatic: false)
        let auto = YouTubeCaptionTrack(languageCode: "en", name: "English (auto-generated)", isAutomatic: true)
        #expect(manual.id != auto.id)
    }
}
