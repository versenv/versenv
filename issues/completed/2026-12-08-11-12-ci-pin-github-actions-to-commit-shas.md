# GitHub Actions を commit SHA で参照する

- Priority: High
- Created: 2026-12-08 11:12 JST
- Completed: 2026-12-08 11:19 JST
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

- [x] すべての workflow の `uses:` を 40 桁の commit SHA と `# vX.Y.Z` の comment で参照する。 SHA は各 action の公式 repo のタグから引き、公開から 7 日以上経った version を選ぶ — PR #64 の `.github/workflows/*.yml` 。対応は PR #64 の本文の表
- [x] 使っていない `id-token: write` を外す — PR #64 の `label-checker.yml` 、 `sh-test.yml` 、 `shellcheck.yml` 、 `typo-checker.yml`
- [x] `actions/checkout` に `persist-credentials: false` を付ける — PR #64 の同じ 4 つの workflow (`update-checksums.yml` はもともと付けていた)
- [x] `.github/dependabot.yml` に 7 日の cooldown を設定する — PR #64 の `cooldown.default-days: 7` 。 Dependabot の設定 check も通った
- [x] ~~actionlint が通り、 PR の CI がすべて通る~~
  → actionlint がこの PR で変えた行に何も指摘せず、 PR の CI がすべて通る — PR #64 の CI (shellcheck 、 sh-test 、 offline-test-macos 、 typo-checker 、 label-checker 、 task-list-checker 、 auto-assign) がすべて成功。 actionlint は main にもある `label-checker.yml` の SC2143 を報告するので、元の条件は満たせない。 SC2143 は [2026-12-08-11-19-ci-minimize-permissions-and-checkout-of-label-checker](../2026-12-08-11-19-ci-minimize-permissions-and-checkout-of-label-checker.md) に切り出した

## 解決方法

PR #64 で、すべての `uses:` を commit SHA で参照し、使っていない `id-token: write` を外し、 `actions/checkout` に `persist-credentials: false` を付け、 Dependabot に 7 日の cooldown を設定した。 version は `actions/checkout` v7.0.1 、 `crate-ci/typos` v1.52.2 、 `streetsidesoftware/cspell-action` v9.3.0 、 `hakadoriya/github-actions-paths-filter-alternative` v1.0.2 、 `hakadoriya/github-actions-task-list-checker` v0.0.2 。

## 調査ログ

- 2026-12-08 11:19: 8 つの action の SHA を各公式 repo の `git ls-remote` (annotated tag は `^{}` で peel) で引き、書き換えの直前にもう一度照合した。 `crate-ci/typos` v1.53.0 は公開から 7 日未満なので v1.52.2 にした
- 2026-12-08 11:19: Dependabot の `cooldown` は、 GitHub Actions では `default-days` だけが使える (`semver-*-days` は使えない)。 GitHub Docs の Dependabot options reference で確認した。 cooldown は version update にだけ効き、 security update には効かない
- 2026-12-08 11:19: `actions/checkout` v7 の破壊的変更は、 `pull_request_target` と `workflow_run` で fork の PR を checkout させないこと。この repo の workflow はどちらも使わない
- 2026-12-08 11:19: PR の CI の cspell-action は変更された file しか見ない (`incremental_files_only: true`)。 branch で typo-checker を workflow_dispatch で走らせ、 CSpell 10 で repo 全体の 42 file を検査して指摘 0 を確かめた (https://github.com/versenv/versenv/actions/runs/47969664385)。 `crate-ci/typos` は PR の CI でも repo 全体を見る
- 2026-12-08 11:19: `update-checksums.yml` は PR では動かない (schedule と手動だけ)。 `actions/checkout` を v6.1.0 から v7.0.1 にした影響は、次の実行で確かめる。親 issue [2026-12-08-01-24-feat-verify-checksum-of-downloaded-binaries](2026-12-08-01-24-feat-verify-checksum-of-downloaded-binaries.md) の初回実行と同じ機会になる
- 2026-12-08 11:19: actionlint は `label-checker.yml` の SC2143 を報告する。 main にもある指摘。 label-checker の余分な権限と checkout と合わせて [2026-12-08-11-19-ci-minimize-permissions-and-checkout-of-label-checker](../2026-12-08-11-19-ci-minimize-permissions-and-checkout-of-label-checker.md) に切り出した
- 2026-12-09 04:43: main での `update-checksums` の手動実行 (https://github.com/versenv/versenv/actions/runs/48141177867) で、 `actions/checkout` v7.0.1 が両方の job で動き、 PR #65 ができた
