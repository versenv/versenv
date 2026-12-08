# versenv の script のコード部分に署名する

- Priority: Low
- Created: 2026-12-08 07:42 JST
- Completed:
- Model: Claude Opus 5.5
- Branch:

## 目的

versenv の repo や GitHub account が乗っ取られても、更新の差分を読まない利用者に任意のコードを実行させない。

## 経緯

[2026-12-08-01-24-fix-verify-versenv-scripts-on-install-and-self-update](completed/2026-12-08-01-24-fix-verify-versenv-scripts-on-install-and-self-update.md) で、 script を検証せず利用者の review に寄せる方式 (S) を採った。署名 (同 issue の案 C) は将来の選択肢として残した。

## 優先度根拠

Low 。 S で、差分を読む利用者はコードの書き換えに気付ける。残るのは差分を読まない利用者と自動 merge の運用で、署名には maintainer の作業と鍵の管理が増える。

## 現状・問題

- `versenv self-update` は script を検証しない。コードの差分を checksum の表の変更と分けて示し、表の行の形を検査するだけ
- 守れないもの: 差分を読まずに commit する利用者、更新を自動で merge する運用

## 完了条件

- [ ] 署名するかを決める。署名するなら鍵の種類 (ハードウェア鍵の `ed25519-sk` か、 passphrase 付きの `ed25519` か) と保管場所、紛失時の入れ替え手順を決める
- [ ] 表を除いたコード部分の署名を、今入っている script に埋め込んだ公開鍵で `self-update` が検証し、合わないものを拒否する
- [x] 表の行が `<version> <epoch> <sha256>...` の形だけであることを `self-update` が厳密に検査する — PR #62 の `VersenvCheckTable` で実装済み (表の行が実行時にコードになりうると判明したため、署名を待たずに入れた)
- [ ] 署名がコード部分と合わない状態を CI で落とす
- [ ] 改ざんしたコードを拒否する test がある

## 解決方法

未定。

## 設計方針

- 週次の表の更新には手作業を入れない。表はコードと分けて扱い、署名の対象にしない (`VersenvScriptPart` がすでに分けている)
- 署名の検証には `ssh-keygen -Y verify` を使う見込み。前提の実測は上記の completed issue の調査ログ
