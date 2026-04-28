import Foundation

struct SpaceInfo: Identifiable {
    let id: String
    let title: String
    let duration: Double
    let hasTranslation: Bool
    let processedAt: String
    let segmentCount: Int
}

struct Transcript: Codable {
    let metadata: TranscriptMetadata
    var segments: [Segment]
}

struct TranscriptMetadata: Codable {
    let title: String
    let sourceFile: String
    let duration: Double
    let processedAt: String

    enum CodingKeys: String, CodingKey {
        case title
        case sourceFile = "source_file"
        case duration
        case processedAt = "processed_at"
    }
}

struct Segment: Identifiable, Codable {
    let id: Int
    let start: Double
    let end: Double
    let text: String
    let tokens: [Token]
    var zh: String?
}

struct Token: Codable {
    let surface: String
    let reading: String?
}

enum JobStatus: Equatable {
    case downloading
    case transcribing
    case done
    case error(String)
}

struct TranscriptionJob: Identifiable {
    let id: String
    var status: JobStatus
    let startedAt: Date
    var title: String?
}
