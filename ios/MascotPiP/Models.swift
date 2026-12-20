import Foundation

/// 会話APIのペイロード。仕様は `docs/API.md` / `docs/api.schema.json` と共通。
/// iPhone側がHTTPサーバー、Muse側がクライアントとして接続しに来る。

struct Segment: Codable, Equatable {
    var text: String
    var expression: String?
    var motion: String?
}

struct Reply: Codable {
    var inReplyTo: String?
    var segments: [Segment]
    var detail: String?

    enum CodingKeys: String, CodingKey {
        case inReplyTo = "in_reply_to"
        case segments
        case detail
    }
}

struct Utterance: Codable, Identifiable, Equatable {
    var id: String
    var text: String
    var source: String
    var ts: String
}

struct InboxResponse: Codable {
    var utterances: [Utterance]
}

struct HealthResponse: Codable {
    var status: String
    var version: String
    var queue: Int
}

struct ReplyAccepted: Codable {
    var accepted: Bool
    var segments: Int
}

struct APIError: Codable {
    var error: String
    var message: String?
}

/// motion / expression 名 → クリップ名の対応。
/// v1で用意できているクリップは idle / wave の2本だけ。
/// 未知の名前・未制作のモーションは idle にフォールバックする（API仕様上、無視してよい）。
enum ClipCatalog {
    static func clipName(motion: String?, expression: String?) -> String {
        switch motion {
        case "wave":
            return "wave"
        // TODO: nod / thinking / surprised / idle_smile のクリップを作ったらここに追加する。
        default:
            return "idle"
        }
    }
}
