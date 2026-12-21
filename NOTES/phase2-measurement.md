# Phase 2 の実測手順（十二支 12 種の分離度）

**このファイルは提出 ZIP には入れない。** 開発用の作業メモ。

## なぜ実測するのか

机上で「この印を使う」と決めてしまうと、Vision が読めない印をゲームの必須要素にしてしまう。
認識しない印はそのまま「動かないアプリ」になるので、**どの印を採用するかは計測の結果だけで決める**。

`SealClassifier` は意図的にテンプレートを持たない状態で入っている（`SealTemplateLibrary.empty`）。
`SealTemplates.json` が無いあいだ、分類器は何も返さない。**でっち上げた数値で動いているように
見せない**ための措置。

## 1. 記録する（iPad 実機）

1. 開発ビルドを iPad に入れて起動する。画面下に `RecordingPanel` が出る（`#if DEBUG` 限定）。
2. 印をピッカーで選び、撮影条件を `Lighting and angle` に書く（例: `bright room / front`）。
3. `Record` を押して印を結び、数秒保持してから `Stop`。
   - `REC <印> · <フレーム数> frames · <検出レート>/s` が増えていくことを確認する。
     フレーム数が増えないなら手が映っていない。
   - `nothing recorded` と出たら 1 フレームも撮れていない。
4. 十二支 12 種すべてについて、**条件を変えて複数回**撮る:
   - 明るい室内 / 薄暗い室内 / 逆光
   - 正面 / やや斜め / 手を高く / 手を低く
   - できれば手の大きさの違う人にも協力してもらう
5. `Export N recording(s)` から JSON を書き出して Mac に移す。

## 2. 集計する

書き出した JSON を `NinjutsuMotionTests/Fixtures/` に置き、`SeparabilityAnalyzer` にかける。

```swift
let recording = try HandRecorder.decode(data)
let measurement = SeparabilityAnalyzer.measure(recording)   // 検出率・中心・ばらつき
let report = SeparabilityAnalyzer.report(for: measurements) // 採用／見送りの判定
```

見るもの:
- `detectionRate` — 特徴量を計算できたフレームの割合。**0.8 未満の印は本編に出さない。**
- `separation(between:and:)` — 印どうしの距離。**1.5 未満の組は判別できない。**
- `Rejection` — 見送った理由（検出率不足 / 近すぎる / 枠が埋まった）。

## 3. 採用を決める

`report.selected` に残った印の数で、計画のどの案を採るかが決まる。

| 採用できた数 | 採る案 |
|---|---|
| 10 種 | 理想案（五行配当と後天八卦の並びをそのまま） |
| 6 種 | 退避案 A（各属性の主印のみ + 共通の構え） |
| 4〜5 種 | 退避案 B（本編を 3 属性 + Earth に絞る） |

決まったら `SeparabilityAnalyzer.template(from:)` でテンプレートを作り、
`SealTemplates.json` としてアプリのリソースに入れる。

## 4. あわせてやること

- **五行配当と二十四山の対応を出典で裏取りする。** アプリ内で教育内容として出す以上、
  間違った対応を載せない。現時点で未確認の部分は計画書の注記を参照。
- 実機で `vision failures:` が増え続けないかを見る。増えるなら向きか構成が疑わしい。
