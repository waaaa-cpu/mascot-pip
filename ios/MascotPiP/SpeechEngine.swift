import AVFoundation
import Foundation

/// 音声合成の抽象化。Android版 `TtsEngine` と同じ発想で、実装を差し替えられる境界にする。
///
/// - v1: `SystemSpeechEngine`（AVSpeechSynthesizer、iOS標準TTS）
/// - 段階2/3: Irodori-TTS v5 PDD2 Core ML 版に差し替える想定
///   （`docs/PIP_IOS.md` §1(d) 参照。約1.46GB、iOS 18以降、オフライン合成可。
///    Swift Package / サンプルは Corvelis/irodori-tts-coreml。
///    差し替え時はこのプロトコルを実装した `IrodoriSpeechEngine` を追加し、
///    `MascotController` の初期化で切り替える。）
protocol SpeechEngine: AnyObject {
    /// テキストを読み上げ、読み終わったら戻る。
    func speak(_ text: String) async
    /// 読み上げを打ち切る（PiPの一時停止 = segment打ち切り、に使う）。
    func stop()
}

final class SystemSpeechEngine: NSObject, SpeechEngine, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var continuation: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) async {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            continuation = cont
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        resume()
    }

    private func resume() {
        continuation?.resume()
        continuation = nil
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didFinish utterance: AVSpeechUtterance) {
        resume()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didCancel utterance: AVSpeechUtterance) {
        resume()
    }
}
