# SEALWEAVER (NinjutsuMotion)

Swift Student Challenge 2027 応募作品。iPadOS/iOS、カメラ + Vision のハンドポーズ検出で
十二支の印を結び、術を発動する。**オフライン完結・3 分で完走・クラッシュと遅延を出さない。**

**レビューは軽量モデルの別エージェント（`plan-reviewer` / `code-reviewer`）が先に回し、Blocker ゼロで合格**（小さな変更は対象外）。

## プロジェクト固有のレビュー観点

- **クラッシュしない** — 強制アンラップ・`try!`・`fatalError` を使わない。カメラ／権限／Vision の失敗経路を握りつぶさない（審査中に落ちると失格事由）。
- **メインアクターを詰まらせない** — `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`。キャプチャと推論、そして値型は `nonisolated`。
- **行き止まりを作らない** — カメラ拒否・非搭載・シミュレータでも 3 分の体験を完走できること。
- **文言は英語で String Catalog へ** — ハードコードしない。やり取りとコメントは日本語、プロダクトの中身だけ英語。
- **色相だけで状態を表さない** — 形・ラベル・音のいずれかを必ず添える。
- **IP の線引き** — 十二支の印・遁術・五行配当・後天八卦は実在文化なので使う。特定作品のキャラ名・意匠・固有の術名は書かない。
- **呼び出し元のない定義を置かない** — 先回りを書かない。必要になったフェーズで呼び出し元とまとめて足す（既定値以外を渡す呼び出し元が無い引数も同じ）。
- **状態を見るガードは `await` の後に置く** — 待っているあいだに状態が変わる。開始処理の入口で確認する。

## 進め方

- **シミュレータ・実機への導入は自分でやらない** — build と test までで止める。`simctl install` / `simctl launch` / `devicectl` は走らせない（ユーザーが手元で行う）。画面を見てほしいときは、確認してほしい点を言葉で伝える。
- **ビルド確認は 1 コマンド、まとまりごとに 1 回** — 行き先を探し直さない。編集のたびには回さず、1 つの観点を直し終えるごとに 1 回。
  `xcodebuild -project NinjutsuMotion/NinjutsuMotion.xcodeproj -scheme NinjutsuMotion -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build test`
- **一部を変えるのにファイル全文を書き直さない** — 差分だけ当てる。全文を書くのは新規か、大半が変わるときだけ。
- **Xcode が再整形した差分は戻さない** — `project.xcproj` と `Localizable.xcstrings` は `xcodebuild` のたびに書き換わる。意味が変わらないならそのままにして、報告に 1 行書く。
