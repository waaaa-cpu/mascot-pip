import AVKit
import SwiftUI
import UIKit

/// AVPlayerLayer を表示し、AVPictureInPictureController で PiP 化するビュー。
/// PiPで見えるのはこの映像だけ（字幕などのSwiftUIオーバーレイはPiPには出ない）。
struct PlayerView: UIViewRepresentable {
    let player: AVPlayer
    @Binding var pipController: AVPictureInPictureController?

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.backgroundColor = .black

        if AVPictureInPictureController.isPictureInPictureSupported(),
           let controller = AVPictureInPictureController(playerLayer: view.playerLayer) {
            controller.delegate = context.coordinator
            // ホーム画面へ出たときに自動でPiP化する（iOS 14.2+）。
            controller.canStartPictureInPictureAutomaticallyFromInline = true
            context.coordinator.controller = controller
            DispatchQueue.main.async {
                pipController = controller
            }
        }
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.playerLayer.player = player
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, AVPictureInPictureControllerDelegate {
        var controller: AVPictureInPictureController?

        func pictureInPictureControllerWillStartPictureInPicture(
            _ pictureInPictureController: AVPictureInPictureController) {
            NSLog("[PiP] will start")
        }

        func pictureInPictureControllerDidStopPictureInPicture(
            _ pictureInPictureController: AVPictureInPictureController) {
            // PiPを閉じるとアプリはサスペンド対象に戻り、会話APIサーバーも止まる。
            // これは仕様として割り切る（docs/PIP_IOS.md）。
            NSLog("[PiP] did stop")
        }

        func pictureInPictureController(
            _ pictureInPictureController: AVPictureInPictureController,
            failedToStartPictureInPictureWithError error: Error) {
            NSLog("[PiP] failed to start: \(error)")
        }
    }
}

final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // layerClass を AVPlayerLayer にしているため安全。
        layer as! AVPlayerLayer
    }
}
