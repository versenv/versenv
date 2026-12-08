# GitHub Actions を commit SHA で参照する

- Priority: High
- Created: 2026-12-08 11:12 JST
- Completed:
- Model: Claude Opus 5.5
- Branch: feature/update-pin-github-actions

## 目的

action の repo が乗っ取られてタグや branch が書き換えられても、検証していないコードを CI で動かさない。

## 経緯

- Dependabot の PR https://github.com/versenv/versenv/pull/54 が `actions/checkout` 6 → 7 、 `hakadoriya/github-actions-paths-filter-alternative` 、 `streetsidesoftware/cspell-action` 8 → 9 を、タグのまま上げようとした
- maintainer の判断で PR 54 を閉じ、すべての action を commit SHA で参照する PR に置き換える

## 優先度根拠

High 。タグや branch は action の repo の持ち主が書き換えられるので、乗っ取られた action は次の CI で動く。 `crate-ci/typos@master` は branch を参照しており、 push のたびに中身が変わる。

## 現状・問題

- `update-checksums.yml` だけが commit SHA で参照している。他の 5 つの workflow はタグか branch で参照している
  - `actions/checkout@v6` (label-checker 、 sh-test 、 shellcheck 、 typo-checker)
  - `hakadoriya/github-actions-paths-filter-alternative@v1.0.1` (sh-test 、 shellcheck)
  - `hakadoriya/github-actions-task-list-checker@v0.0.2` (task-list-checker)
  - `crate-ci/typos@master` 、 `streetsidesoftware/cspell-action@v8` (typo-checker)
- label-checker 、 sh-test 、 shellcheck 、 typo-checker は `id-token: write` を持つが、 OIDC を使う step はない
- `actions/checkout` は既定で token を `.git` の設定に残し、後の step から読める。 token を使う git 操作をする workflow はない
- `.github/dependabot.yml` に cooldown がなく、公開直後の version を Dependabot がすぐ提案する

## 完了条件

- [ ] すべての workflow の `uses:` を 40 桁の commit SHA と `# vX.Y.Z` の comment で参照する。 SHA は各 action の公式 repo のタグから引き、公開から 7 日以上経った version を選ぶ
- [ ] 使っていない `id-token: write` を外す
- [ ] `actions/checkout` に `persist-credentials: false` を付ける
- [ ] `.github/dependabot.yml` に 7 日の cooldown を設定する
- [ ] actionlint が通り、 PR の CI がすべて通る

## 解決方法

未定。

## 調査ログ
