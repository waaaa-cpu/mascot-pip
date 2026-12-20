import Foundation
import Network

/// 会話APIのHTTPサーバー（docs/API.md）。
/// iPhone側が待ち受け、Muse側（bridge/bridge.py）がTailscale経由で接続しに来る。
///
/// - GET  /health          認証不要。死活確認
/// - GET  /inbox?timeout=  発言のロングポール（最大30秒）
/// - POST /reply           返事（segments/detail）の受け取り
/// - /health 以外は Authorization: Bearer <token> 必須
///
/// 依存ライブラリなしで NWListener 上に最小限のHTTP/1.1を実装している。
/// 段階1はTailscale（WireGuard）の内側前提で平文HTTP。TLS化は段階2。
final class ConversationServer {
    struct Request {
        var method: String
        var path: String
        var query: [String: String]
        var headers: [String: String]
        var body: Data
    }

    /// リクエスト処理はアプリ側（MascotController）が担う。
    /// ロングポールのため、応答は非同期に返してよい。
    typealias Handler = (Request, @escaping (Int, Data) -> Void) -> Void

    private let port: UInt16
    private let handler: Handler
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "jp.mascot.agent.server")

    init(port: UInt16 = 8765, handler: @escaping Handler) {
        self.port = port
        self.handler = handler
    }

    func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.stateUpdateHandler = { state in
            NSLog("[Server] listener state: \(state)")
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - Connection handling

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }

            if let request = Self.parse(buffer) {
                self.handler(request) { status, body in
                    self.respond(connection, status: status, body: body)
                }
                return
            }
            if isComplete || error != nil {
                connection.cancel()
                return
            }
            // ヘッダ or ボディがまだ揃っていない。続きを読む。
            // ただし無限に溜めない（64KB上限）。
            if buffer.count > 65536 {
                self.respond(connection, status: 400,
                             body: Self.errorBody("bad_request", "request too large"))
                return
            }
            self.receive(connection, buffer: buffer)
        }
    }

    private func respond(_ connection: NWConnection, status: Int, body: Data) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        default: reason = "Internal Server Error"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: application/json; charset=utf-8\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    static func errorBody(_ code: String, _ message: String? = nil) -> Data {
        let obj = APIError(error: code, message: message)
        return (try? JSONEncoder().encode(obj)) ?? Data("{}".utf8)
    }

    // MARK: - Parsing

    /// ヘッダ＋Content-Length分のボディが揃ったら Request を返す。未完なら nil。
    static func parse(_ buffer: Data) -> Request? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = buffer.range(of: separator) else { return nil }
        let headerData = buffer[..<headerEnd.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }

        var lines = headerText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return nil }
        let method = String(requestLine[0])
        let target = String(requestLine[1])

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerEnd.upperBound
        guard buffer.count - bodyStart >= contentLength else { return nil }
        let body = Data(buffer[bodyStart..<(bodyStart + contentLength)])

        let parts = target.split(separator: "?", maxSplits: 1)
        let path = String(parts[0])
        var query: [String: String] = [:]
        if parts.count == 2 {
            for pair in parts[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    query[String(kv[0])] = String(kv[1])
                        .removingPercentEncoding ?? String(kv[1])
                }
            }
        }
        return Request(method: method, path: path, query: query,
                       headers: headers, body: body)
    }
}
