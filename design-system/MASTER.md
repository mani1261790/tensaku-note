# 添削ノート: Native document editor

UI/UX Pro Maxを用いて設計を再検討。対象はmacOS / iPadOSの文書アプリ。

## 採用する指針
- 原稿と添削コメントはPDFコンテンツ。操作UIは標準のToolbar / Popover / Formに限定。
- システムフォント・意味付きforegroundStyle・標準間隔を使用。ライト/ダークとアクセシビリティ設定に追従。
- 独自のガラス背景、ガラスの多重適用、不要な装飾を除去。
- 編集は grouped Form: 本文、色、配置。色と配置には項目名を付ける。色は赤・青・緑・橙のプリセット＋右端に標準ColorPicker。
- コマンドはSF Symbols。キャンセル/完了はiPadで標準toolbar placement、Macのpopoverではヘッダー内の標準glassボタン。help / accessibilityLabelを維持。
- 新規はツールバー起点、既存コメントは紙面の対象位置起点のpopover。
- @FocusStateで入力フォーカスを制御。Escapeはキャンセル、Command+Returnは完了。
- 自動配置が初期値。左右の手動指定を保持。
- iPadの操作領域は44ptを確保。小さい幅では編集popoverをsheetへ適応。
- 変更確定前は原稿を変更しない。削除は確認を挟む。

## 採用しない一般検索結果
スキルのdesign-system検索はWeb向けHero/CTA、AIチャット、Inter、独自配色を提案したが、今回のネイティブ文書編集には適用しない。
SwiftUIスタックのFocusState指針、UXのタッチ領域/重複送信防止を採用する。

## Apple公式資料
https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass
https://developer.apple.com/design/human-interface-guidelines/toolbars

## レビュー時に保持する制約
コメントのサイドバーを作らない。紙面コメントに囲み枠を付けない。A4中央/A3横出力を保持。

起動時は標準のPDFファイル選択。新規PDFの作成は提供しない。コメント追加はplus.bubble、保存はsquare.and.arrow.down。保存名に_添削済を付け、元PDFと編集用コピーを分離する。
