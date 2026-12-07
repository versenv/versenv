# install.sh と self-update が versenv の script を検証せずに取得する

- Priority: Medium
- Created: 2026-12-08 01:24 JST
- Completed:
- Model: Claude Opus 5.5
- Branch:

## 目的

利用者が versenv の script を取得・更新する経路の信頼の起点を固くする。

## 経緯

[issue 2026-12-08-01-24](2026-12-08-01-24-feat-verify-checksum-of-downloaded-binaries.md) の議論で判明。各 script に checksum の表を埋め込むと、その表は script の取得経路で利用者に届く。この経路が書き換えられると表ごと差し替えられる。

## 優先度根拠

Medium 。 versenv の GitHub account や repo が侵害されると全利用者に波及するが、利用者の repo に commit された script は `self-update` しない限り書き換わらないため、 HashiCorp の件より緊急度は低い。

## 現状・問題

- `install.sh` と各 script の `versenv self-update` は `https://raw.githubusercontent.com/versenv/versenv/HEAD/bin/<tool>` を検証せずに取る
- README の one-liner も同じく HEAD を取る

## 完了条件

- [ ] 取得する script を、書き換えできない参照 (tag や release など) に固定するか、署名で検証する方式を決める
- [ ] 決めた方式を `install.sh` ・ `versenv self-update` ・ README に反映する
- [ ] 改ざんされた script を拒否する test がある

## 解決方法

未定。

## 設計方針

未定。
