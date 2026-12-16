#!/usr/bin/env bash
# git-daily: 日々の Git 操作の補助。ファイルの中身は出さない（ファイル名と件数だけ）。
#
#   run.sh status            今の状態（ブランチ、GitHub との差、未記録の変更、最近の担当者、前回の本番反映）
#   run.sh deploy-list       前回本番に上げてから変わったファイルの一覧（FTP で上げるもの）
#   run.sh mark-deployed     「本番に上げた」印（deploy-日時 のタグ）を付けて GitHub に送る
#
# Windows では Claude Code の Bash（Git Bash）で、macOS / Linux ではそのまま動く。git 以外は使わない。

set -u

g() { git -c core.quotepath=false "$@"; }

need_repo() {
  if [ "$(g rev-parse --is-inside-work-tree 2>/dev/null)" != "true" ]; then
    echo "✗ ここは Git のリポジトリではありません。先に site-to-repo スキルでリポジトリにしてください。"
    exit 2
  fi
  cd "$(g rev-parse --show-toplevel)" || exit 2
}

last_deploy() { g describe --tags --match 'deploy-*' --abbrev=0 2>/dev/null; }

# ---------------------------------------------------------------- status

cmd_status() {
  need_repo
  local branch upstream ahead behind n line
  branch="$(g symbolic-ref --short -q HEAD || echo '（ブランチなし）')"
  echo "== 今の状態 =="
  echo "ブランチ: $branch"

  upstream="$(g rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)"
  if [ -z "$upstream" ]; then
    echo "⚠ GitHub とのつながりがありません（一度もプッシュしていないか、ブランチの紐付けがない）"
  else
    if ! g fetch -q 2>/dev/null; then
      echo "⚠ GitHub に接続できませんでした。下の差は、前回つないだ時点のものです"
    fi
    set -- $(g rev-list --left-right --count "HEAD...$upstream" 2>/dev/null || echo "0 0")
    ahead="$1"; behind="$2"
    echo "GitHub との差: 手元だけにある記録 ${ahead}件 / GitHub だけにある記録 ${behind}件"
    if [ "$behind" -gt 0 ] && [ "$ahead" -gt 0 ]; then
      echo "  → 両方に新しい記録があります。プルして合わせる必要があります（ぶつかる可能性あり）"
    elif [ "$behind" -gt 0 ]; then
      echo "  → GitHub の方が新しい。作業の前にプルしてください"
    elif [ "$ahead" -gt 0 ]; then
      echo "  → まだ GitHub に上げていない記録があります"
    else
      echo "  → GitHub と同じです"
    fi
  fi

  n="$(g diff --name-only --diff-filter=U | wc -l | tr -d ' ')"
  if [ "$n" -gt 0 ]; then
    echo "⚠ ぶつかっている（コンフリクト）ファイル: ${n}件"
    g diff --name-only --diff-filter=U | sed 's/^/  - /'
  fi

  n="$(g status --porcelain | wc -l | tr -d ' ')"
  if [ "$n" -eq 0 ]; then
    echo "記録していない変更: なし"
  else
    echo "記録していない変更: ${n}件（ファイル名だけ。M=変更 A=追加 D=削除 ??=新しいファイル）"
    g status --porcelain | head -20 | sed 's/^/  /'
    [ "$n" -gt 20 ] && echo "  ほか $((n - 20))件"
  fi

  # 手元とGitHubの両方の記録で数える（--all。取ってきたばかりの他人の記録も入る）
  echo "最近30日に記録した人（手元と GitHub の記録）:"
  n="$(g log --all --since=30.days --format='%an' 2>/dev/null | sort -u | wc -l | tr -d ' ')"
  if [ "$n" -eq 0 ]; then
    echo "  なし"
  else
    g log --all --since=30.days --format='%an' | sort | uniq -c | sort -rn | sed 's/^ *\([0-9]*\) /  \1件 /'
  fi
  if [ "$n" -ge 2 ]; then
    echo "  → 2人以上が触っています。mainブランチに直接プッシュせず、ブランチとプルリクエストを使ってください"
  fi

  line="$(last_deploy)"
  if [ -n "$line" ]; then
    echo "前回の本番反映: $line（そのあとの記録 $(g rev-list --count "$line..HEAD")件）"
  else
    echo "前回の本番反映: 記録なし（本番に上げたら mark-deployed で印を付けると、次から上げるファイルの一覧が出せる）"
  fi
}

# ---------------------------------------------------------------- deploy-list

cmd_deploy_list() {
  need_repo
  local base="${1:-}"
  [ -n "$base" ] || base="$(last_deploy)"
  if [ -z "$base" ]; then
    echo "✗ 前回の本番反映の印がありません。比べる起点を指定してください（例: run.sh deploy-list <コミット>）"
    echo "  本番がいまの状態と同じなら、run.sh mark-deployed で印だけ付けておくと、次から使えます"
    return 2
  fi
  if [ -n "$(g status --porcelain)" ]; then
    echo "⚠ 記録していない変更があります。一覧に入るのは記録（コミット）済みの変更だけです"
  fi
  echo "== 前回の本番反映（$base）から変わったファイル =="
  echo "（A=追加 M=変更 D=削除 R=名前の変更。.gitignore で外したファイルと .git は入りません）"
  local list
  list="$(g diff --name-status "$base"..HEAD)"
  if [ -z "$list" ]; then
    echo "変わったファイルはありません"
    return 0
  fi
  printf '%s\n' "$list" | sed 's/^/  /'
  echo
  echo "→ FTP では A と M を上げる。D はサーバーからも消すかを人が決める。R は新しい名前で上げ、古い名前を消すかを人が決める"
  echo "→ 上げ終わったら mark-deployed で印を付ける"
}

# ---------------------------------------------------------------- mark-deployed

cmd_mark_deployed() {
  need_repo
  if [ -n "$(g status --porcelain)" ]; then
    echo "✗ 記録していない変更があります。本番に上げた内容と記録が一致しないので、先に記録してください"
    return 1
  fi
  local tag
  tag="deploy-$(date '+%Y%m%d-%H%M')"
  g tag -a "$tag" -m "本番に反映（$(g config user.name)）" || return 1
  echo "✓ 印を付けました: $tag（$(g log -1 --format='%h %s')）"
  if g rev-parse --abbrev-ref --symbolic-full-name '@{u}' >/dev/null 2>&1; then
    if g push -q origin "$tag" 2>/dev/null; then
      echo "✓ GitHub にも送りました"
    else
      echo "⚠ GitHub に送れませんでした。あとで「git push origin $tag」を実行してください"
    fi
  fi
}

# ----------------------------------------------------------------

case "${1:-}" in
  status)        shift; cmd_status "$@" ;;
  deploy-list)   shift; cmd_deploy_list "$@" ;;
  mark-deployed) shift; cmd_mark_deployed "$@" ;;
  *)
    echo "使い方: run.sh status | deploy-list [起点] | mark-deployed"
    exit 2 ;;
esac
