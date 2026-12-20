import AVKit
import Foundation
import SwiftUI

/// アプリ全体の状態と会話ループ。
///
/// 流れ:
/// 1. ユーザーが入力欄から発言 → キューに入る
/// 2. Muse側が GET /inbox（ロングポール）で発言を取得
/// 3. Muse側が POST /reply で segments/detail を返す
/// 4. segments を順に「クリップ切り替え＋字幕＋読み上げ」、detail はパネル表示のみ
@MainActor
final class MascotController: ObservableObject {
    let clipPlayer = ClipPlayer()
    private let speech: SpeechEngine = SystemSpeechEngine()
    private var server: ConversationServer?

    @Published var subtitle: String = ""
    @Published var detail: String = ""
    @Published var serverRunning: Bool = false
    @Published var log: [String] = []
    @Published var pipController: AVPictureInPictureController?

    /// Bearerトークン。bridge側の MASCOT_TOKEN と一致させること。
    /// 既定値は開発用。実運用では必ず変更する（設定画面から変更可、UserDefaults保存）。
    @Published var token: String {
        didSet { UserDefaults.standard.set(token, forKey: "mascot.token") }
    }
    let port: UInt16 = 8765
    let version = "0.1.0"

    private var utteranceQueue: [Utterance] = []
    private var waiters: [(id: UUID, respond: (Int, Data) -> Void)] = []
    private var utteranceCounter = 0
    private var speakingTask: Task<Void, Never>?

    init() {
        token = UserDefaults.standard.string(forKey: "mascot.token") ?? "dev-token"
        clipPlayer.onPausedByUser = { [weak self] in
            // PiPの一時停止 = 読み上げ中のsegmentを打ち切る（docs/PIP_IOS.md §3）。
            self?.speech.stop()
        }
    }

    func startAll() {
        clipPlayer.start()
        startServer()
    }

    // MARK: - Server

    func startServer() {
        guard server == nil else { return }
        let server = ConversationServer(port: port) { [weak self] request, respond in
            Task { @MainActor in
                self?.handle(request, respond: respond)
            }
        }
        do {
            try server.start()
            self.server = server
            serverRunning = true
            appendLog("サーバー開始: port \(port)")
        } catch {
            appendLog("サーバー開始失敗: \(error)")
        }
    }

    func stopServer() {
        server?.stop()
        server = nil
        serverRunning = false
        appendLog("サーバー停止")
    }

    private func handle(_ request: ConversationServer.Request,
                        respond: @escaping (Int, Data) -> Void) {
        switch (request.method, request.path) {
        case ("GET", "/health"):
            let body = HealthResponse(status: "ok", version: version,
                                      queue: utteranceQueue.count)
            respond(200, encode(body))

        case ("GET", "/inbox"):
            guard authorized(request) else { return respondUnauthorized(respond) }
            let timeout = min(max(Int(request.query["timeout"] ?? "25") ?? 25, 0), 30)
            if !utteranceQueue.isEmpty {
                respond(200, encode(InboxResponse(utterances: drainQueue())))
            } else if timeout == 0 {
                respond(200, encode(InboxResponse(utterances: [])))
            } else {
                // ロングポール: 発言が来るかタイムアウトまで応答を保留する。
                let id = UUID()
                waiters.append((id: id, respond: respond))
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(timeout) * 1_000_000_000)
                    guard let self,
                          let index = self.waiters.firstIndex(where: { $0.id == id })
                    else { return }
                    let waiter = self.waiters.remove(at: index)
                    waiter.respond(200, self.encode(InboxResponse(utterances: [])))
                }
            }

        case ("POST", "/reply"):
            guard authorized(request) else { return respondUnauthorized(respond) }
            do {
                let reply = try JSONDecoder().decode(Reply.self, from: request.body)
                guard !reply.segments.isEmpty else {
                    respond(400, ConversationServer.errorBody(
                        "bad_request", "segments must not be empty"))
                    return
                }
                play(reply: reply)
                respond(200, encode(ReplyAccepted(
                    accepted: true, segments: reply.segments.count)))
            } catch {
                respond(400, ConversationServer.errorBody(
                    "bad_request", "invalid JSON: \(error.localizedDescription)"))
            }

        case (_, "/health"), (_, "/inbox"), (_, "/reply"):
            respond(405, ConversationServer.errorBody("method_not_allowed"))

        default:
            respond(404, ConversationServer.errorBody("not_found"))
        }
    }

    private func authorized(_ request: ConversationServer.Request) -> Bool {
        request.headers["authorization"] == "Bearer \(token)"
    }

    private func respondUnauthorized(_ respond: (Int, Data) -> Void) {
        respond(401, ConversationServer.errorBody("unauthorized"))
    }

    private func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
    }

    // MARK: - Utterances

    func submitUtterance(text: String, source: String = "text") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        utteranceCounter += 1
        let formatter = ISO8601DateFormatter()
        let utterance = Utterance(
            id: String(format: "u-%04d", utteranceCounter),
            text: trimmed,
            source: source,
            ts: formatter.string(from: Date()))
        utteranceQueue.append(utterance)
        appendLog("発言: \(trimmed)")
        // ロングポール中のMuse側がいたら即座に渡す。
        if let waiter = waiters.first {
            waiters.removeFirst()
            waiter.respond(200, encode(InboxResponse(utterances: drainQueue())))
        }
    }

    private func drainQueue() -> [Utterance] {
        let drained = utteranceQueue
        utteranceQueue.removeAll()
        return drained
    }

    // MARK: - Reply playback

    func play(reply: Reply) {
        if let detail = reply.detail {
            self.detail = detail
        }
        speakingTask?.cancel()
        speech.stop()
        speakingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for segment in reply.segments {
                if Task.isCancelled { break }
                let clip = ClipCatalog.clipName(motion: segment.motion,
                                                expression: segment.expression)
                self.clipPlayer.playClip(named: clip, loop: clip == "idle")
                self.subtitle = segment.text
                await self.speech.speak(segment.text)
            }
            self.subtitle = ""
            self.clipPlayer.backToIdle()
        }
    }

    /// ブリッジなしで動作確認するための定型返事。
    func playDemoReply() {
        play(reply: Reply(
            inReplyTo: nil,
            segments: [
                Segment(text: "やっほー、片岡さん！", expression: "smile", motion: "wave"),
                Segment(text: "PiPのテストだよ。ホーム画面に戻ってみて。",
                        expression: "default", motion: "none"),
            ],
            detail: "これはアプリ内蔵のデモ返事です。Muse側ブリッジ（bridge/bridge.py）"
                + "から POST /reply されると、同じ経路で再生されます。"))
    }

    func startPiP() {
        guard let pipController else {
            appendLog("PiPコントローラ未初期化（非対応端末の可能性）")
            return
        }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else {
            pipController.startPictureInPicture()
        }
    }

    private func appendLog(_ line: String) {
        log.append(line)
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }
}
