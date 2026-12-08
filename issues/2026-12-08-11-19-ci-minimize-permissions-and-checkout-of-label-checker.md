# label-checker の権限と checkout を最小にする

- Priority: Low
- Created: 2026-12-08 11:19 JST
- Completed:
- Model: Claude Opus 5.5
- Branch:

## 目的

label-checker が使わない権限と checkout を持たないようにする。

## 経緯

[2026-12-08-11-12-ci-pin-github-actions-to-commit-shas](completed/2026-12-08-11-12-ci-pin-github-actions-to-commit-shas.md) の作業中 (PR #64) に見つけた。その PR では範囲外として残した。

## 優先度根拠

Low 。 `pull_request` で動くので fork からの PR の token は読み取りだけで、余分な権限もすべて読み取り。

## 現状・問題

- `.github/workflows/label-checker.yml` の job が `statuses: read` 、 `checks: read` 、 `repository-projects: read` を持つ。 step が使うのは `gh pr view` 、 `gh label list` 、 `gh pr edit --add-label` だけ
- `gh pr view` に PR を探させるためだけに、 PR の branch を名前で checkout している (`ref: ${{ github.event.pull_request.head.ref }}`)。 PR 番号を `gh` に渡せば checkout は要らない。 fork からの PR では base の repo にその branch が無いので checkout が失敗するはず (未確認)
- actionlint が SC2143 (`[[ -n "$(... | grep ...)" ]]` の代わりに `grep -q` を使う) を報告する。 `set -o pipefail` の下で `grep -q` が早く閉じると `gh` が SIGPIPE で失敗しうるので、単純な置き換えでは直せない

## 完了条件

- [ ] label-checker の job が step の使う権限だけを持つ
- [ ] label-checker が checkout せず、 PR 番号で `gh` を呼ぶ
- [ ] actionlint が label-checker に何も報告しない
- [ ] type の無い title の PR で job が失敗し、 conventional commit の type を title に持つ PR に label が付くことを確かめる

## 解決方法

未定。
