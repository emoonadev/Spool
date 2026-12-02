import Foundation

extension YouTubeClient {
    /// A video's details and its Up Next list.
    func watchDetails(videoId: String) async throws -> YouTubeWatchDetails {
        let data = try await self.request("next", body: ["videoId": videoId], ttl: APICache.TTL.songMetadata)
        return YouTubeWatchParser.parse(data, videoId: videoId)
    }

    /// More related videos.
    func relatedContinuation(_ token: String) async throws -> (videos: [YouTubeVideo], continuation: String?) {
        let data = try await self.request("next", body: ["continuation": token], ttl: APICache.TTL.songMetadata)
        return YouTubeWatchParser.parseRelatedContinuation(data)
    }

    /// A page of comments: the video's comments token, a sort's token, a thread's replies token,
    /// or the next page of any of them.
    func comments(_ token: String) async throws -> YouTubeCommentsPage {
        let data = try await self.request("next", body: ["continuation": token])
        return YouTubeCommentsParser.parse(data)
    }
}
