# install.sh と self-update が versenv の script を検証せずに取得する

- Priority: Medium
- Created: 2026-12-08 01:24 JST
- Completed: 2026-12-08 07:42 JST
- Model: Claude Opus 5.5
- Branch: feature/fix-self-update-review

## 目的

利用者が versenv の script を取得・更新する経路の信頼の起点を固くする。

## 経緯

[issue 2026-12-08-01-24](../2026-12-08-01-24-feat-verify-checksum-of-downloaded-binaries.md) の議論で判明。各 script に checksum の表を埋め込むと、その表は script の取得経路で利用者に届く。この経路が書き換えられると表ごと差し替えられる。

## 優先度根拠

Medium 。 versenv の GitHub account や repo が侵害されると全利用者に波及するが、利用者の repo に commit された script は `self-update` しない限り書き換わらないため、 HashiCorp の件より緊急度は低い。

## 現状・問題

- `install.sh` と各 script の `versenv self-update` は `https://raw.githubusercontent.com/versenv/versenv/HEAD/bin/<tool>` を検証せずに取る
- README の one-liner も同じく HEAD を取る
- 旧 `SubcommandSelfUpdate` は固定の `/tmp/versenv/bin` に download し、元の script をそこへ退避してから `diff -u` を出して差し替えていた
  - 同じ machine の別の user が先に `/tmp/versenv` を作っておけば、download から差し替えまでの間に中身を替えられる
  - 取れたものが versenv の script かを確かめずに置き換える
  - `diff -u` では毎週変わる checksum の表の差分にコードの変更が埋もれる
- `install.sh` は script を置き場所へ直接 download するため、途中で切れると壊れた script が残る
- `install.sh` の使い方のコメントが存在しない `download.sh` を指していた

## 完了条件

- [x] ~~取得する script を、書き換えできない参照 (tag や release など) に固定するか、署名で検証する方式を決める~~
  → 固定も署名もせず、更新の差分を利用者が review する前提に寄せる方式 (S) に決めた。経緯は「## 決定の経緯」
- [x] ~~決めた方式を `install.sh` ・ `versenv self-update` ・ README に反映する~~
  → S の内容を下の条件に分けて置き換えた
- [x] ~~改ざんされた script を拒否する test がある~~
  → S は script を検証しないため取り下げた。代わりに、コードの変更が表の変更に紛れないことを確かめる test を置く
- [x] `versenv self-update` が、コードの差分を checksum の表の変更と分けて示し、コードが変わったときに警告する — 全 23 個の `bin/*` の `VersenvSelfUpdate` と `VersenvScriptPart` 。 `tests/self_update_test.sh` の "a change to the code"
- [x] 表の変更として、追加・削除された版を示し、記録済みの版の checksum が変わったときに警告する — `VersenvReportTableChanges` 。 test の "a new table" と "a changed checksum"
- [x] 表の here-document にコードを紛れ込ませても、コードの差分として示される — `VersenvScriptPart` は bash と同じく最初の `EOF` だけの行で here-document を閉じる。 test の "code after the here-document of the table" 、 "code on the line that opens the here-document" 、 "a row that ends the here-document early"
- [x] 表の行が `<version> <published epoch> <sha256>...` の形でない download を拒否する。実行時も、表の公開時刻が数字でない版を算術式で評価する前に拒否する — `VersenvCheckTable` と `VersenvCheckCooldown` 。 test の "a row whose published time is not a number" 、 "a row with a field that is not a sha256" 、 `tests/verify_test.sh` の "refuses a published time that is not a number, without evaluating it"
- [x] 全 23 個の script が自分自身への更新を受け付ける — test の "<tool> updates to itself"
- [x] 同じ program の versenv script でない download を拒否し、元の script を残す — `VersenvCheckScript` 。 test の "a failed download" 、 "an error page" 、 "a script without a table" 、 "the script of another program" 、 "two tables"
- [x] `versenv self-update` は `mktemp -d` で作った場所に download し、同じ directory の一時ファイルから rename で差し替える。 `install.sh` も同じく rename で置く — test の "self-update keeps the script when the download breaks off" 、 "install.sh keeps the script when the download fails" 、 "install.sh keeps the script when the download breaks off"
- [x] README と SPEC.md に、更新の review と、初回の取得が GitHub を信じることを書く — README.md の「`versenv self-update`」節、 SPEC.md の「Updating the scripts」節
- [x] `install.sh` の使い方のコメントを直す — install.sh:5-6
- [x] `tests/self_update_test.sh` を `tests/run.sh` と CI の `offline-test-macos` (bash 3.2) で走らせる

## 解決方法

- PR #62 で実装した
- script を検証しない。利用者は script を自分の repo に commit して使うので、 `self-update` の結果は利用者の repo の差分として現れる。その review を防御とし、 `self-update` はその review をしやすくする
- 表は `# BEGIN versenv checksums` と `# END versenv checksums` の間の here-document の行。それ以外の行は here-document を開く行と閉じる行も含めてすべてコードとして扱う
- 詳細は SPEC.md の「Updating the scripts」節と、各 script の `VersenvSelfUpdate` のコメント

## 設計方針

- 手作業・鍵・release を増やさない
- コードと表を分けて扱う処理は、将来コード部分だけに署名する場合 (下記の案 C) の前提をそのまま満たす

## 決定の経緯

- 2026-12-08 07:17: 検討した案 (repo や GitHub account の乗っ取りを守る範囲に入れるかが分かれ目)
  - A: script 全体を GitHub の外の鍵で署名し、その公開鍵を利用者の手元の script に埋め込む。乗っ取りも防げるが、週次の表の更新のたびに maintainer が手元で署名する作業が要る
  - B: 不変の release に固定し、 `self-update` は公開から N 日経った release だけを取る。自動化できるが、 N 日以内に気付かれない乗っ取りは防げない
  - maintainer の判断: 週次の手作業は容認しない。 A を却下
- 2026-12-08 07:24: 案 C を提示
  - C: 表を除いたコード部分だけを GitHub の外の鍵で署名し、表は行の形式だけを厳密に検査する。週次の表の更新は自動のまま、乗っ取られても任意のコードは実行させない。コードを変える PR のたびに署名が要り、鍵の保管と紛失時の入れ替え手順が要る
  - maintainer の判断: もっと簡単な方式を求めた
- 2026-12-08 07:31: 案 S を採用。署名は将来の選択肢として残す ([2026-12-08-07-42-feat-sign-the-code-of-versenv-scripts.md](../2026-12-08-07-42-feat-sign-the-code-of-versenv-scripts.md))
  - 守る: 差分を読む利用者は、 repo が乗っ取られてもコードの書き換えに気付ける。コードの変更は普段まれなので目立つ
  - 守らない: 差分を読まずに commit する利用者、更新を自動で merge する運用、 one-liner で取った直後の実行、初回の取得
  - 既に配った script (v0.1.0 を含む) の `self-update` は旧来の処理で HEAD を取る。新しい表示になるのはその次の更新から

## 調査ログ

- 2026-12-08 07:17: 署名の検証に使えそうな道具の実測 (案 A と C のため)
  - macOS 標準の `/usr/bin/ssh-keygen -Y verify` (OpenSSH 10.3) は、正しい署名を通し、改ざんした script を拒否した
  - macOS 標準の openssl (LibreSSL 3.3.6) は Ed25519 の鍵を読めない。検証は ssh-keygen ですることになる
  - ubuntu:24.04 、 debian:stable-slim 、 alpine:3 の最小 image には `ssh-keygen` が無い。 `curl` も無く、 versenv を使うにはどのみち何かを追加で入れる環境
  - GitHub の Immutable releases はこの repo で無効。 GitHub の文書では、有効にしても過去の release には遡って効かない
  - 署名や固定を過去に試して失敗した履歴は、 git log と issues には無い
- 2026-12-08 07:42: `tests/self_update_test.sh` を変更前の main の script に対して走らせると 31 件失敗し、変更後は bash 5 と `/bin/bash` 3.2 の両方で全件通った
- 2026-12-08 07:53: PR #62 の commit に対する自動の security review が、表の行を「データ」とみなす前提を指摘した。調べると、表の行は実行時にコードになりうる
  - `VersenvCheckCooldown` は行の公開時刻を `((now - published < cooldown))` で評価する。 bash の算術式は変数の値を式として評価し、その中の配列の添字にある command substitution を実行する
  - 公開時刻を `PATH[$(touch …)]` にした行で、 bash 5 と `/bin/bash` 3.2 の両方で touch が実行された。算術式はその後エラーになり、 cooldown の判定を素通りして program まで起動した (`tests/verify_test.sh` の回帰 test で再現)
  - S では表の変更を版の一覧でしか示さないので、この行は review で見えない。表だけの更新でコードを実行させられる
  - 対処: `self-update` は表の全行が `<version> <published epoch> <sha256>...` の形であることを確かめ、そうでなければ拒否する (`VersenvCheckTable`)。実行時も公開時刻が数字であることを確かめてから算術式に渡す
  - 表の他の欄: 版は実行時に `^[0-9A-Za-z][0-9A-Za-z._+-]*$` で検査済み。 sha256 は文字列の完全一致でしか比べない (`VersenvContains`)。 `VersenvStableVersions` は公開時刻を awk の数値として扱う
- 2026-12-08 08:05: 公開済みの v0.1.0 の script も、公開時刻を同じく算術式で評価する。悪意のある行が届くのは script の更新経由だけで、旧 `self-update` はそれを `diff -u` の全文で示す。修正を含む release (v0.1.1) を出すかは maintainer の判断待ち
- 2026-12-08 11:03: maintainer の判断で v0.1.1 を出す。 README の修正 (PR #63) の merge 後に出す
