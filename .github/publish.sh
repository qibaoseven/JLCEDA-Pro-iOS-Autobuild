#!/usr/bin/env bash
# 把构建日志与产物推送到独立分支（builds/ios），这样没有 Actions 日志/artifacts 权限的环境
# 也能直接 git fetch 读到完整日志和未签名 ipa。
# 用法: publish.sh <branch> <file>...
set -euo pipefail

BRANCH="${1:?branch name required}"
shift

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

mkdir -p /tmp/publish
for f in "$@"; do
  if [ ! -e "$f" ]; then
    echo "missing: $f"
    continue
  fi
  size=$(stat -f%z "$f" 2>/dev/null || stat -c%s "$f")
  if [ "$size" -gt 50000000 ]; then
    echo "compressing $(basename "$f") (${size} bytes, over the 50 MB publish limit)"
    gzip -9 -c "$f" > "/tmp/publish/$(basename "$f").gz"
  else
    cp -v "$f" /tmp/publish/
  fi
done

if [ -z "$(ls -A /tmp/publish 2>/dev/null)" ]; then
  echo "nothing to publish"
  exit 0
fi

STATUS="FAILED"
if grep -q '^xcodebuild_exit=0$' /tmp/publish/meta.txt 2>/dev/null && grep -q '^app_found=1$' /tmp/publish/meta.txt 2>/dev/null; then
  STATUS="SUCCESS"
elif grep -q '^build_job_result=' /tmp/publish/job-status.txt 2>/dev/null; then
  # macOS job was queued/dropped or failed before producing meta.txt
  STATUS="NO_MACOS_RESULT ($(grep '^build_job_result=' /tmp/publish/job-status.txt | head -1))"
fi

{
  echo "# build ${STATUS}"
  echo
  echo "- date: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  echo "- commit: ${GITHUB_SHA:-local}"
  echo "- ref: ${GITHUB_REF_NAME:-unknown}"
  echo "- run: ${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-0}"
  echo
  if [ -f /tmp/publish/job-status.txt ]; then
    echo "## job status"
    echo '```'
    cat /tmp/publish/job-status.txt
    echo '```'
    echo
  fi
  echo "## meta"
  echo '```'
  cat /tmp/publish/meta.txt 2>/dev/null || echo '(no meta)'
  echo '```'
  echo
  echo "## files"
  for f in /tmp/publish/*; do
    printf -- "- %s (%s bytes)\n" "$(basename "$f")" "$(stat -f%z "$f" 2>/dev/null || stat -c%s "$f")"
  done
} > /tmp/publish/BUILD.md

# 用 orphan 分支保证 builds/ios 永远只有最新一次构建，不累积历史体积。
git checkout --orphan "$BRANCH" >/dev/null 2>&1
git rm -rf --cached . >/dev/null 2>&1
find . -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
cp -r /tmp/publish/. .
git add -A
git commit -q -m "build ${GITHUB_SHA:-local}" || echo "nothing new to commit"
if ! git push -f origin "$BRANCH" 2>&1 | tail -5; then
  echo "push to $BRANCH failed" >&2
  exit 1
fi
git ls-remote --heads origin "refs/heads/$BRANCH"