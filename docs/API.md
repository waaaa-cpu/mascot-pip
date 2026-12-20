# 会話 API 仕様 (段階1)

スマホ側 Foreground Service が HTTP サーバーとして待ち受け、
AI 本体 (Muse) が **クライアントとして接続を取りに来る**。
スマホ側から Muse へは接続しない（Muse の VM は着信を受けないため）。

- ベース URL: `http://<phone-tailnet-host>:8765`
- 認証: 全エンドポイント（`/health` を除く）に
  `Authorization: Bearer <token>` が必須。不一致は `401`。
- Content-Type: `application/json; charset=utf-8`
- スキーマ: `docs/api.schema.json`

## トランスポートについて

通信は Tailscale (WireGuard) の内側で完結する前提のため、
段階1は平文 HTTP + Bearer トークンでよい。
段階2で HTTPS (TLS 1.3 / 1.2) + 証明書ピンニングを追加する。
トークンと証明書は「tailnet に入れた第三者」への防御であり、
tailnet 自体の暗号化の代替ではない。

## GET /health

認証不要。死活確認用。

レスポンス `200`:

```json
{"status": "ok", "version": "0.1.0", "queue": 0}
```

`queue` は未取得の発言数。

## GET /inbox — 発言の取得（ロングポール）

クエリ: `?timeout=<秒>`（省略時 25、最大 30）

新しい発言がある、またはタイムアウトするまで応答を保留する。
タイムアウト時は空配列で `200` を返す（エラーではない）。

レスポンス `200`:

```json
{
  "utterances": [
    {
      "id": "u-0001",
      "text": "明日の天気を教えて",
      "source": "voice",
      "ts": "2026-11-29T13:00:00+09:00"
    }
  ]
}
```

- `source`: `voice`（音声認識）/ `text`（入力欄）/ `double_tap`（キャラへのダブルタップで開いた入力）
- 取得した発言はキューから消える（at-most-once）。Muse 側は `id` で重複を弾くこと。

## POST /reply — 返事の返却

リクエスト:

```json
{
  "in_reply_to": "u-0001",
  "segments": [
    {"text": "こんばんは、届いてるよ。", "expression": "smile", "motion": "wave"},
    {"text": "明日は晴れるよ。", "expression": "default", "motion": "none"}
  ],
  "detail": "明日の天気: 晴れ、最高 18℃ / 最低 9℃。洗濯日和です。"
}
```

- `segments[]`: 読み上げ単位。文ごとに分割し、1 文を短く保つ
  （TTS の生成時間が律速になるため。段階3でも 15 秒 / 文が上限目安）。
  - `expression`: モーフ名。例 `default` / `smile` / `surprised`。
    モデルに無い名前は無視してよい。
  - `motion`: モーション名。例 `none` / `wave` / `nod`。
    アプリ側に無い名前は無視してよい。
- `detail`: 画面パネル専用。**読み上げない**。長文はこちらに寄せる。
- 定型セリフ（あいさつ等）は段階2以降、事前生成 WAV で代替してよい。

レスポンス `200`:

```json
{"accepted": true, "segments": 2}
```

## エラー

| コード | 意味 |
|---|---|
| 400 | JSON 不正 / 必須フィールド不足。`{"error":"bad_request","message":"..."}` |
| 401 | Bearer トークン不一致・欠落 |
| 404 | 未知のパス |
| 405 | メソッド不一致 |
| 500 | サーバー内部エラー。`{"error":"internal"}` |

## シーケンス

```
Muse  ── GET /inbox?timeout=25 ──▶ スマホ (保留)
ユーザー ── 発言 ──▶ スマホ (キューに追加 → /inbox が返る)
Muse  ── POST /reply (segments/detail) ──▶ スマホ
スマホ: segments を順に TTS + 表情/モーション再生、detail をパネル表示
Muse  ── GET /inbox ... (ループ)
```
