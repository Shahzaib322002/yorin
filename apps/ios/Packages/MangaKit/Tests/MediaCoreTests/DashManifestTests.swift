import Foundation
import Testing
@testable import MediaCore

struct DashManifestTests {
    static let mpd = """
    <?xml version="1.0" encoding="utf-8"?>
    <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT20S">
      <Period id="0" start="PT0.0S">
        <AdaptationSet contentType="video" lang="jpn">
          <Representation id="0" mimeType="video/mp4" codecs="avc1.4d401f" bandwidth="900000" width="1280" height="720">
            <SegmentTemplate timescale="24000" initialization="init$RepresentationID$.m4s" \
    media="$RepresentationID$-seg_$Number%05d$.m4s" startNumber="1">
              <SegmentTimeline><S t="0" d="120000" r="2"/><S d="60000"/></SegmentTimeline>
            </SegmentTemplate>
          </Representation>
        </AdaptationSet>
        <AdaptationSet contentType="audio" lang="jpn">
          <Representation id="1" mimeType="audio/mp4" codecs="mp4a.40.2" bandwidth="96000">
            <BaseURL>audio/</BaseURL>
            <SegmentTemplate timescale="1000" initialization="a-init.m4s" media="a-$Time$.m4s" duration="10000"/>
          </Representation>
        </AdaptationSet>
      </Period>
    </MPD>
    """

    static let url = URL(string: "https://cdn.test/v/manifest.mpd?x=1")!

    @Test func masterListsVideoVariantsAndAudioRenditions() throws {
        let data = Data(Self.mpd.utf8)
        #expect(DashManifest.isManifest(data))
        let master = try #require(DashManifest.master(data, url: Self.url) {
            URL(string: "https://cdn.test/v/manifest.mpd#yorin-dash=\($0)")!
        })
        #expect(master.contains("#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"jpn\",DEFAULT=YES"))
        #expect(master.contains("BANDWIDTH=996000,RESOLUTION=1280x720,CODECS=\"avc1.4d401f,mp4a.40.2\",AUDIO=\"aud\""))
        #expect(master.contains("manifest.mpd#yorin-dash=0"))
    }

    @Test func videoPlaylistFollowsTheTimeline() throws {
        let playlist = try #require(DashManifest.mediaPlaylist(Data(Self.mpd.utf8), url: Self.url, representation: "0"))
        #expect(playlist.contains("#EXT-X-MAP:URI=\"https://cdn.test/v/init0.m4s\""))
        #expect(playlist.contains("#EXTINF:5.00000,\nhttps://cdn.test/v/0-seg_00001.m4s"))
        #expect(playlist.contains("#EXTINF:2.50000,\nhttps://cdn.test/v/0-seg_00004.m4s"))
        #expect(playlist.hasSuffix("#EXT-X-ENDLIST\n"))
        #expect(playlist.contains("#EXT-X-TARGETDURATION:5"))
    }

    @Test func audioPlaylistUsesBaseURLAndFixedDurations() throws {
        let playlist = try #require(DashManifest.mediaPlaylist(Data(Self.mpd.utf8), url: Self.url, representation: "1"))
        #expect(playlist.contains("#EXT-X-MAP:URI=\"https://cdn.test/v/audio/a-init.m4s\""))
        #expect(playlist.contains("https://cdn.test/v/audio/a-10000.m4s"))
        #expect(!playlist.contains("a-20000"))
    }

    @Test func liveAndForeignDocumentsAreRejected() {
        let live = Self.mpd.replacingOccurrences(of: "type=\"static\"", with: "type=\"dynamic\"")
        #expect(DashManifest.master(Data(live.utf8), url: Self.url) { $0.isEmpty ? Self.url : Self.url } == nil)
        #expect(!DashManifest.isManifest(Data("#EXTM3U".utf8)))
    }

    @Test func durationsAndTemplates() {
        #expect(DashManifest.duration("PT23M40.0S") == 1420)
        #expect(DashManifest.duration("PT1H") == 3600)
        #expect(DashManifest
            .substitute("a$$b$Number%03d$-$Bandwidth$", id: "x", bandwidth: 5, number: 7, time: nil) == "a$b007-5")
        #expect(StreamContainer.sniff("https://x/y/manifest.mpd?t=1") == .hls)
    }
}
