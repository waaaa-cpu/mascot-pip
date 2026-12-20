import SwiftUI

struct ContentView: View {
    @StateObject private var controller = MascotController()
    @State private var inputText: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // キャラ映像（PiPの元になる映像。字幕はアプリ内表示のみで、
                    // PiP小窓には映像だけが出る点に注意）。
                    ZStack(alignment: .bottom) {
                        PlayerView(player: controller.clipPlayer.player,
                                   pipController: $controller.pipController)
                            .aspectRatio(9 / 16, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        if !controller.subtitle.isEmpty {
                            Text(controller.subtitle)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.55),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .padding(.bottom, 12)
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            controller.startPiP()
                        } label: {
                            Label("PiPで浮かせる", systemImage: "pip.enter")
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            controller.playDemoReply()
                        } label: {
                            Label("デモ返事", systemImage: "play.circle")
                        }
                        .buttonStyle(.bordered)
                    }

                    // 入力欄: ここから送った発言をClaude側が /inbox で取得する。
                    HStack {
                        TextField("クマに話しかける", text: $inputText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(send)
                        Button("送信", action: send)
                            .buttonStyle(.borderedProminent)
                            .disabled(inputText.trimmingCharacters(
                                in: .whitespaces).isEmpty)
                    }

                    if !controller.detail.isEmpty {
                        GroupBox("詳細（読み上げない情報）") {
                            Text(controller.detail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    GroupBox("接続設定") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("サーバー")
                                Spacer()
                                Text(controller.serverRunning
                                     ? "待ち受け中 (port \(controller.port))"
                                     : "停止中")
                                    .foregroundStyle(controller.serverRunning
                                                     ? .green : .secondary)
                            }
                            HStack {
                                Text("Bearerトークン")
                                TextField("token", text: $controller.token)
                                    .textFieldStyle(.roundedBorder)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                            }
                            Text("bridge側の MASCOT_TOKEN と同じ値にすること。"
                                 + "既定値 dev-token のまま使わないこと。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(controller.serverRunning
                                   ? "サーバーを止める" : "サーバーを開始") {
                                if controller.serverRunning {
                                    controller.stopServer()
                                } else {
                                    controller.startServer()
                                }
                            }
                        }
                    }

                    if !controller.log.isEmpty {
                        GroupBox("ログ") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(controller.log.enumerated()),
                                        id: \.offset) { _, line in
                                    Text(line)
                                        .font(.caption.monospaced())
                                        .frame(maxWidth: .infinity,
                                               alignment: .leading)
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("クマ PiP")
        }
        .onAppear {
            controller.startAll()
        }
    }

    private func send() {
        controller.submitUtterance(text: inputText)
        inputText = ""
    }
}

#Preview {
    ContentView()
}
