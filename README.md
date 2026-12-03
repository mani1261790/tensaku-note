# 添削ノート

Mac・iPad向けのPDFコメントビューアー／エディターです。原稿とコメントを一枚の紙面に表示し、色付きの下線と引き出し線で関連づけます。コメント用のサイドバーや囲み枠はありません。

## Macで使う

[Releases](https://github.com/mani1261790/tensaku-note/releases/latest)からZIPをダウンロードして展開し、「添削ノート.app」をアプリケーションフォルダーに入れて開きます。macOS 14以降、Apple Silicon Mac向けです。Liquid Glassの外観はmacOS 26以降で利用できます。

1. ファイル選択画面でPDFを開きます。既存コメントも紙面の余白に表示します。
2. 原稿の文字を選ぶと、そのすぐ近くに吹き出しの＋ボタンが現れます。押すと選択箇所にコメントを追加できます。右クリックの「選択部分にコメントを追加」、⌘⇧Mも使えます。
3. 本文・色を指定してチェックボタンで反映します。紙面上のコメントをクリックすると再編集できます。
4. 保存ボタンまたは⌘Sで、A3のコメント付きPDFを書き出します。名前には「_添削済」を付け、元ファイルとは別に保存します。

色は赤・青・緑・橙のプリセットと自由指定。「文字の向き」はコメントの縦書き／横書き、「余白の位置」はコメントを置く辺です。どちらも既定は自動。原文の書字方向は選択範囲から推定し、原文の組版は変更しません。ページ全体の90度回転、ページ移動、横長原稿のスクロール方向選択にも対応します。

アプリメニューの「アップデートを確認…」からSparkleによる更新確認ができます。更新情報とアプリはGitHub Releasesで配信します。PDF内容は端末内で処理し、更新サーバーへ送信しません。

## PDFの扱い

- 縦長原稿はA3横、横長原稿はA3縦を使用します。横書きの選択部分は左右、縦書きは上下の余白を優先します。
- 縦横混在で四辺に余白が必要な場合は、原稿を縮小します。常にA4等倍になるわけではありません。
- コメント全文を紙面に組み、収まらなければ継続ページへ分割します。
- PDF標準注釈にコメント本文を保持します。再編集用の元PDFも出力に埋め込むため、このアプリで開き直して編集できます。他のPDFアプリでは紙面と注釈本文を閲覧できます。
- スキャンPDFのOCR、返信階層、パスワード入力、縦中横・ルビの編集は未対応です。短い選択では書字方向を推定できない場合があり、その際はコメントを横書きで表示します。
- 縦書きコメントも入力欄は標準の横書きです。確定後の紙面を縦組みで表示します。

iPad版は共通実装とビルド確認の段階です。タッチ操作・実機保存の検証は未完了で、現在はMac版を優先しています。

## 開発

Xcode 26以降とPython 3を使用します。アイコンは `Native/Resources/AppIcon.icon` のIcon Composer形式です。

```sh
scripts/fetch-sparkle.sh
python3 Native/create_project.py
xcodebuild -project Native/TensakuNote.xcodeproj -scheme TensakuNote \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath Native/build-mac CODE_SIGNING_ALLOWED=NO build
scripts/test-mac.sh
```

署名付きRelease版は `TENSAKU_SIGN_IDENTITY` に自分のDeveloper ID証明書名を指定して `scripts/build-mac.sh` で作成します。署名・公証・更新配信は [配布手順](docs/mac-release.md)を参照してください。

テスト用PDFはコードから生成します。個人のPDF・添削資料・秘密鍵はこのリポジトリに含めません。書字方向と自動配置の設計は [設計書](docs/comment-writing-design.md)、UIの方針は [デザイン指針](design-system/MASTER.md)に記載しています。

Sparkleのライセンスは [ThirdPartyNotices.txt](Native/Resources/ThirdPartyNotices.txt) に収録しています。
