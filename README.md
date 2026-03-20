# TunnelMenu

macOS メニューバーから SSH トンネル (autossh) を管理するアプリ。

## 要件

- macOS 13+
- Swift 5.9+
- `/opt/homebrew/bin/autossh`

## ビルド・実行

```bash
swift build -c release
.build/release/TunnelMenu
```

## サーバー一覧

| 名前 | ホスト | ポートフォワード |
|------|--------|-----------------|
| Builder | builder | 3000, 8080, 3007, 18080 |
| Grappa | goro@grappa | 3000, 8080, 3007, 18080 |
| Tequila | tequila | 3000, 8080, 3007, 18080 |
| NtmgWorkspace | ntmgworkspace | 3000, 8080, 3007, 18080 |

## 使い方

- メニューバーのアイコンからサーバーを選択して接続
- 接続中のサーバーをクリックで切断
- 別のサーバーをクリックで自動切り替え
