# 添削ノートのiPad版

## ビルド

Xcode 26以降で `Native/TensakuNote.xcodeproj` を開き、`TensakuNotePad` スキームを選ぶ。対応端末はiPadのみ。iPadOS 17以降、縦横の両方向に対応する。Mac版とPDF処理を共有し、SparkleとMac用の権限は含めない。iPadだけをビルドする場合はSparkleの取得は不要。

プロジェクトの生成元は `Native/create_project.py`。構成変更時はこのファイルを修正し、`python3 Native/create_project.py` で再生成する。iPad版のバージョンとビルド番号は `Native/Info-iPad.plist` で管理する。

```sh
scripts/check-ipad.sh
```

このコマンドは未署名の実機向けアーカイブを作り、端末種別、アイコン、PDFの関連付け、回転対応、Sparkleの混入の有無を調べる。未署名の成果物は配布しない。

## UIテスト

GitHub Actions の iPad ワークフローは、アーカイブ検査の後にiPadシミュレーターで図のドラッグ、本文入力、確定、余白の開閉、一点の指定とキャンセルを検証する。テスト用に生成した図を使い、実際のファイル選択は省く。スクリーンショットは実行結果の iPad-screenshots に7日間保存する。

ローカルで再現する場合は、iPadシミュレーターを起動し、次を実行する。

```sh
xcodebuild -project Native/TensakuNote.xcodeproj -scheme TensakuNotePad \
  -configuration Debug -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' \
  -parallel-testing-enabled NO SWIFT_ACTIVE_COMPILATION_CONDITIONS=IPAD_UI_FIXTURE test
```

端末名はインストール済みの機種に合わせる。通常のアプリは書類ブラウザから起動する。UIテスト用の条件は実機では無効。

## 実機とTestFlight

1. Xcodeで開発チームを選択し、対象のiPadを接続して実行する。開発用IPAは署名に使用したプロビジョニングプロファイルの対象端末に限定される。IPA、署名ファイルやプロファイルをGitHubへ置かない。
2. 「ファイル」で端末内とiCloud DriveのPDFを開く。文字・図・一点の注釈、キーボード表示中の入力、Apple Pencil、回転と画面分割、A3書き出し、原本保護、再読込と編集を確認する。
3. 配布するチームで明示的なBundle IDとApp Store Connectのアプリレコードを確認する。配布用の署名設定を整え、同じバージョンを再提出するときはビルド番号を増やす。
4. XcodeのProduct → ArchiveからOrganizerで検証し、App Store Connectへアップロードする。処理完了後に輸出コンプライアンス情報とテスト情報を確認し、TestFlightの内部テストを開始する。

詳しくはAppleの[ビルドのアップロード](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)と[TestFlightの概要](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)を参照。
