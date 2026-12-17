#!/usr/bin/env bash
# site-to-repo: 運用中のサイトのフォルダを GitHub のリポジトリにするための補助。
# どのコマンドも、サイトのファイルの「中身」は出力しない（ファイル名と件数だけ）。
# Claude が読んだ内容は Anthropic のサーバーへ送られるため、値を Claude に見せないことが目的。
#
#   run.sh preflight          環境と今のフォルダの確認（git init もここで行う）
#   run.sh template           .gitignore のひな形を置く（すでにあれば何もしない）
#   run.sh ignore <パス>...    人が名前を挙げたファイル・フォルダを .gitignore に足す（中身は開かない）
#   run.sh unignore <パス>... 上で足した行を消す（除外しすぎを戻す）
#   run.sh check [--add]      記録されるファイルの検査。--add で ⚠ のファイルをそのまま .gitignore に足す
#   run.sh check --cached     git add のあとの最終確認（実際に記録されるもの）
#   run.sh ok <パス>...        人が中身を確認して「問題ない」と判断したファイルを記録する
#   run.sh remote <URL>       GitHub のリポジトリが公開になっていないか確かめる
#   run.sh gh                 gh（GitHub CLI）が使えるか（入っているか・ログイン済みか）
#   run.sh gh-install         gh を入れる（Windows: winget / macOS: brew）。人の了承を得てから
#   run.sh gh-login           gh で GitHub にログインする（ブラウザで入れるコードを表示して待つ）
#   run.sh create <組織>/<名前>  gh で非公開リポジトリを作る（公開では作らない）
#
# Windows では Claude Code の Bash（Git Bash）で動く。git と curl 以外は使わない（gh は任意）。

set -u

SK_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OK_NAME="site-to-repo-ok"      # 人が確認済みのファイルの一覧（.git の中に置くので記録には入らない）

g() { git -c core.quotepath=false "$@"; }

# 中身の検査に使うパターン（拡張正規表現）
# パスワードらしき代入: $db_pass = '...'; / define('DB_PASSWORD', '...') / "token": "..." / password=...
P_SECRET="(pass(word|wd)?|pwd|secret|api[_-]?key|auth[_-]?key|access[_-]?key|private[_-]?key|token|salt)[a-z0-9_]*['\"]?[[:space:]]*(=>|=|:|,)[[:space:]]*['\"]?[^\$'\"[:space:],;()][^'\"[:space:],;()]{2,}"
# DB への接続（パスワードを直接書いていることが多い）
P_DB="(mysqli?_connect|mysqli_real_connect|new[[:space:]]+mysqli|new[[:space:]]+PDO)[[:space:]]*\\("
# URL に埋め込んだ ID・パスワード（ftp://user:pass@host など）
P_URL="[a-z][a-z0-9+.-]*://[^/[:space:]:@'\"]+:[^@[:space:]'\"/]+@"
# 鍵・トークン（大文字小文字を区別）
P_KEY="-----BEGIN [A-Z ]*PRIVATE KEY-----|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|xox[abpr]-[A-Za-z0-9-]{10,}"
# 個人情報（会社の連絡先の掲載はよくあるので、1ファイルに PII_MIN 件以上で要確認にする）
P_MAIL="[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.[A-Za-z]{2,}"
P_TEL="0[0-9]{1,4}-[0-9]{1,4}-[0-9]{3,4}|0[789]0[0-9]{8}"
PII_MIN=5
BIG_BYTES=$((50 * 1024 * 1024))   # GitHub は 50MB で警告、100MB で拒否

at_top() {   # リポジトリの一番上にいるか
  [ "$(g rev-parse --is-inside-work-tree 2>/dev/null)" = "true" ] && [ -z "$(g rev-parse --show-prefix 2>/dev/null)" ]
}

ok_file() { echo "$(g rev-parse --git-dir)/$OK_NAME"; }

# ---------------------------------------------------------------- preflight

cmd_preflight() {
  local bad=0
  echo "== 環境と今のフォルダの確認 =="
  if ! command -v git >/dev/null 2>&1; then
    echo "✗ git が見つかりません → Git for Windows（https://gitforwindows.org/）を入れてください"
    return 1
  fi
  echo "✓ $(git --version)"

  local name email
  name="$(g config user.name 2>/dev/null || true)"
  email="$(g config user.email 2>/dev/null || true)"
  if [ -n "$name" ] && [ -n "$email" ]; then
    echo "✓ 記録に残る名前: $name <$email>"
  else
    echo "✗ 記録に残る名前・メールが未設定です → 人に聞いて設定する:"
    echo "    git config --global user.name \"山田 太郎\""
    echo "    git config --global user.email \"yamada@example.co.jp\""
    bad=1
  fi

  echo "  フォルダ: $(pwd)"
  case "$(pwd)" in
    *OneDrive*|*Dropbox*|*"Google Drive"*|*GoogleDrive*|*/Box/*)
      echo "⚠ 同期フォルダ（OneDrive / Dropbox など）の中です。.git の中身まで同期され、壊れることがあります。"
      echo "  → 同期されない場所（例: C:\\work\\サイト名）へコピーしてから作業するのがおすすめです"
      bad=1 ;;
  esac

  if g rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    if [ -n "$(g rev-parse --show-prefix)" ]; then
      echo "✗ このフォルダは別のリポジトリ（$(g rev-parse --show-toplevel)）の中にあります。サイトのフォルダを別の場所へ移してください"
      return 1
    fi
    local n
    n="$(g rev-list --count HEAD 2>/dev/null || echo 0)"
    if [ "$n" -gt 0 ]; then
      echo "⚠ すでに Git の記録が ${n} 件あります。過去の記録にパスワードが入っていないかは、この検査では分かりません。"
      echo "  → このまま上げるか、記録なしのコピーから始め直すかを人が決めてください（.git を消すのは人の判断で）"
      return 2
    fi
    echo "✓ Git の準備はできています（まだ記録はありません）"
  else
    g init -q -b main 2>/dev/null || { g init -q && g symbolic-ref HEAD refs/heads/main; }
    echo "✓ Git の準備をしました（git init。この PC の中だけで、どこにも送っていません）"
  fi

  if [ -f .gitignore ]; then
    echo "✓ .gitignore があります"
  else
    echo "✗ .gitignore がありません → 人が除外するファイルを書く必要があります（run.sh template でひな形を置けます）"
    bad=1
  fi

  local files
  files="$(find . -path ./.git -prune -o -type f -print 2>/dev/null | wc -l | tr -d ' ')"
  echo "  ファイル数: ${files}"

  # gh は任意（リポジトリの作成を Claude に任せるときだけ使う）。無くても進められる
  gh_state
  case $? in
    0) echo "✓ gh: ログイン済み（リポジトリの作成も Claude が行えます）" ;;
    1) echo "  gh: 入っていますが、GitHub にログインしていません（作成を Claude に任せるなら run.sh gh-login）" ;;
    *) echo "  gh: 入っていません（リポジトリは人がブラウザで作る。Claude に任せるなら run.sh gh-install）" ;;
  esac
  return $bad
}

# ---------------------------------------------------------------- gh

GH=""
find_gh() {   # PATH に無くても、入れた直後の場所を探す（Windows は再起動まで PATH が古いことがある）
  GH="$(command -v gh 2>/dev/null || true)"
  [ -n "$GH" ] && return 0
  local c
  for c in "/c/Program Files/GitHub CLI/gh.exe" "/c/Program Files (x86)/GitHub CLI/gh.exe" \
           "${LOCALAPPDATA:-/nonexistent}/Programs/GitHub CLI/gh.exe" \
           /opt/homebrew/bin/gh /usr/local/bin/gh; do
    if [ -x "$c" ]; then GH="$c"; return 0; fi
  done
  return 1
}

gh_state() {   # 0=ログイン済み 1=未ログイン 2=入っていない
  find_gh || return 2
  "$GH" auth status -h github.com >/dev/null 2>&1 && return 0
  return 1
}

cmd_gh() {
  gh_state
  case $? in
    0) echo "✓ gh: $("$GH" --version | head -1)"
       echo "✓ GitHub にログイン済み: $("$GH" api user --jq .login 2>/dev/null)"
       echo "  入っている組織: $("$GH" org list 2>/dev/null | tr '\n' ' ')"
       return 0 ;;
    1) echo "✓ gh: $("$GH" --version | head -1)"
       echo "✗ GitHub にログインしていません → run.sh gh-login"
       return 1 ;;
    *) echo "✗ gh が入っていません → 人の了承を得て run.sh gh-install（またはブラウザで作る）"
       return 2 ;;
  esac
}

cmd_gh_install() {
  if find_gh; then echo "✓ すでに入っています: $("$GH" --version | head -1)"; return 0; fi
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
      if ! command -v winget >/dev/null 2>&1 && ! command -v winget.exe >/dev/null 2>&1; then
        echo "✗ winget が見つかりません → https://cli.github.com/ から Windows 用のインストーラーを入れてください"
        return 1
      fi
      echo "GitHub CLI（GitHub 公式）を入れます。画面に「変更を許可しますか」が出たら「はい」を押してください。"
      winget install --id GitHub.cli -e --source winget --accept-source-agreements --accept-package-agreements ;;
    Darwin)
      if ! command -v brew >/dev/null 2>&1; then
        echo "✗ Homebrew がありません → https://cli.github.com/ から macOS 用を入れてください"
        return 1
      fi
      brew install gh ;;
    *)
      echo "→ https://github.com/cli/cli#installation の手順で入れてください（この OS では自動で入れません）"
      return 1 ;;
  esac
  if find_gh; then
    echo "✓ 入りました: $("$GH" --version | head -1)"
    echo "→ 次に run.sh gh-login"
  else
    echo "⚠ 入ったはずですが見つかりません。Claude のアプリを再起動してから、もう一度 run.sh gh を"
    return 1
  fi
}

cmd_gh_login() {
  find_gh || { echo "✗ gh が入っていません → run.sh gh-install"; return 2; }
  if "$GH" auth status -h github.com >/dev/null 2>&1; then
    echo "✓ すでにログイン済み: $("$GH" api user --jq .login 2>/dev/null)"
  else
    echo "ブラウザでのログインを始めます。下に出る8桁のコードを、人が https://github.com/login/device に入れて承認してください。"
    echo "（2段階認証のスマホが要ります。承認されるまで、このコマンドは待ち続けます）"
    # Enter の入力待ちを飛ばすため改行を1つ渡す。トークンは gh が PC の中に保存し、ここには出さない
    printf '\n' | "$GH" auth login --web -h github.com -p https --skip-ssh-key 2>&1 |
      grep --line-buffered -v -i -E 'clipboard|xsel|xclip|termux|token' || true
    "$GH" auth status -h github.com >/dev/null 2>&1 || { echo "✗ ログインできませんでした。もう一度 run.sh gh-login を"; return 1; }
    echo "✓ ログインしました: $("$GH" api user --jq .login 2>/dev/null)"
  fi
  # git の push / pull でも同じログインを使う（ブラウザのログインが二重にならない）
  "$GH" auth setup-git -h github.com >/dev/null 2>&1 && echo "✓ git も gh のログインを使うようにしました"
}

cmd_create() {
  local slug="${1:-}" vis
  case "$slug" in
    */*) ;;
    *) echo "使い方: run.sh create <組織>/<リポジトリ名>（例: example-co/sample-cafe）"; return 2 ;;
  esac
  case "$slug" in
    */*/*|*[!A-Za-z0-9._/-]*|/*|*/)
      echo "✗ 名前に使えるのは英数字・ハイフン・ピリオド・アンダーバーだけです: $slug"; return 2 ;;
  esac
  gh_state
  case $? in
    0) ;;
    1) echo "✗ gh で GitHub にログインしていません → run.sh gh-login（またはブラウザで作る）"; return 3 ;;
    *) echo "✗ gh が入っていません → ブラウザで作ってください（または run.sh gh-install）"; return 3 ;;
  esac
  if "$GH" repo view "$slug" >/dev/null 2>&1; then
    echo "✗ すでに同じ名前のリポジトリがあります: https://github.com/$slug"
    echo "  → 別の名前にするか、そのリポジトリを使うかを人が決めてください"
    return 1
  fi
  # 公開では作らない（--private を外す変更をしないこと）
  if ! "$GH" repo create "$slug" --private >/dev/null 2>&1; then
    echo "✗ 作れませんでした。組織名の間違いか、組織でリポジトリを作る権限がない可能性があります"
    echo "  → 組織の管理者に確かめるか、ブラウザで作ってください"
    return 1
  fi
  vis="$("$GH" repo view "$slug" --json visibility --jq .visibility 2>/dev/null)"
  if [ "$vis" != "PRIVATE" ]; then
    echo "✗ 作ったリポジトリが非公開になっていません（${vis:-不明}）: https://github.com/$slug"
    echo "  → push しないでください。人が GitHub の画面で Private に変えるか、削除してください"
    return 1
  fi
  echo "✓ 非公開リポジトリを作りました: https://github.com/$slug"
  echo "  URL: https://github.com/$slug.git"
}

# ---------------------------------------------------------------- template

cmd_template() {
  if [ -e .gitignore ]; then
    echo "すでに .gitignore があります。上書きしません。"
    return 0
  fi
  cp "$SK_DIR/templates/gitignore" .gitignore
  echo "✓ .gitignore のひな形を置きました。"
  echo "  よくあるもの（wp-config.php / .env / sftp.json / *.sql / *.zip / *.log など）は最初から入っています。"
  echo "  → 次に run.sh check --add で、サイト固有のものを（中身を開かずに）探して足します。"
}

# ---------------------------------------------------------------- check

classify_name() {   # ファイル名から分かる危ないもの。該当すれば区分を1行出す
  local f="$1" b
  b="$(basename "$f")"
  shopt -s nocasematch
  case "$b" in
    wp-config.php|.env|.env.*|sftp.json|.ftpconfig|.htpasswd|*.pem|*.key|*.ppk|*.p12|*.pfx|id_rsa*|id_ed25519*|*credential*|*secret*|*password*|*passwd*)
      echo "パスワード・鍵のファイル名" ;;
    *.sql|*.sql.gz|*.dump|*.sqlite|*.sqlite3|*.db|*.mdb|*.accdb|*.csv|*.tsv|*.xls|*.xlsx|*.log|*.ndjson|*.jsonl)
      echo "データ・ログのファイル（個人情報が入りやすい）" ;;
    *.zip|*.tar|*.gz|*.tgz|*.7z|*.rar|*.lzh|*.bak|*.old|*.orig|*~|*.swp)
      echo "バックアップ・圧縮ファイル" ;;
  esac
  shopt -u nocasematch
}

grep_count() {   # $1=区分 $2=大文字小文字を区別しないなら -i $3=パターン。結果は「パス<TAB>区分<TAB>件数」
  local label="$1" icase="$2" pat="$3" line
  # -c は「パス:件数」だけを出す。一致した行の中身は出さない
  g grep $SCOPE -I -c $icase -E -e "$pat" -- . ':(exclude).gitignore' 2>/dev/null |
    while IFS= read -r line; do
      printf '%s\t%s\t%s\n' "${line%:*}" "$label" "${line##*:}"
    done
}

cmd_check() {
  local mode="work" add=0 a
  for a in "$@"; do
    case "$a" in
      --cached) mode="cached" ;;
      --add)    add=1 ;;
    esac
  done
  if ! at_top; then
    echo "✗ サイトのフォルダ（git init したところ）で実行してください。先に run.sh preflight を。"
    return 2
  fi
  if [ ! -f .gitignore ]; then
    echo "✗ .gitignore がありません。人が除外するファイルを書いてから検査します（run.sh template）。"
    return 2
  fi

  local tmp list okf total wl
  tmp="$(mktemp)"; list="$(mktemp)"; wl="$(mktemp)"
  okf="$(ok_file)"
  if [ "$mode" = "cached" ]; then
    SCOPE="--cached"
    g ls-files -z --cached > "$list"
  else
    SCOPE="--untracked"
    g ls-files -z --cached --others --exclude-standard > "$list"
  fi

  # ファイル名と大きさ
  total=0
  while IFS= read -r -d '' f; do
    total=$((total + 1))
    local c
    c="$(classify_name "$f")"
    [ -n "$c" ] && printf '%s\t%s\t\n' "$f" "$c" >> "$tmp"
    if [ -f "$f" ]; then
      local s
      s="$(wc -c < "$f" | tr -d ' ')"
      [ "$s" -ge "$BIG_BYTES" ] && printf '%s\t%s\t%s\n' "$f" "大きいファイル(MB)" "$((s / 1024 / 1024))" >> "$tmp"
    fi
  done < "$list"

  # 中身（件数だけ）
  {
    grep_count "パスワードらしき記述" -i "$P_SECRET"
    grep_count "DB接続の記述" -i "$P_DB"
    grep_count "URLに埋め込んだID・パスワード" -i "$P_URL"
    grep_count "鍵・トークンらしき文字列" "" "$P_KEY"
    grep_count "メールアドレス" "" "$P_MAIL"
    grep_count "電話番号" "" "$P_TEL"
  } >> "$tmp"

  [ -f "$okf" ] || : > "$okf"

  echo "== 検査（$( [ "$mode" = cached ] && echo "git add したもの＝実際に記録されるもの" || echo "記録される予定のファイル")） =="
  echo "検査したファイル: ${total}件（.gitignore で除外したものは含みません）"
  echo "※ ファイル名と件数だけを出しています。中身は表示していません。"
  echo

  # 区分をファイルごとにまとめて、要確認 / 参考 / 確認済み に分ける
  awk -F'\t' -v pii_min="$PII_MIN" -v okf="$okf" -v wl="$wl" -v add="$add" '
    BEGIN { while ((getline l < okf) > 0) if (l != "") ok[l] = 1 }
    {
      p = $1; label = $2; n = $3
      if (!(p in seen)) { seen[p] = 1; order[++cnt] = p }
      if (label == "大きいファイル(MB)") txt = "大きいファイル " n "MB"
      else if (n == "") txt = label
      else txt = label " " n "か所"
      det[p] = (det[p] == "" ? txt : det[p] " / " txt)
      if (label == "メールアドレス" || label == "電話番号") { if (n + 0 >= pii_min) warn[p] = 1 }
      else warn[p] = 1
    }
    END {
      nw = nr = nk = 0
      for (i = 1; i <= cnt; i++) {
        p = order[i]
        if (p in ok) k[++nk] = p
        else if (p in warn) w[++nw] = p
        else r[++nr] = p
      }
      if (nw > 0) {
        print "⚠ 人の確認が必要なファイル（" nw "件）"
        for (i = 1; i <= nw; i++) { print "  - " w[i] "  …  " det[w[i]]; print w[i] > wl }
        print ""
      }
      if (nr > 0) {
        print "参考（会社の連絡先の掲載など、よくあるもの。気になれば確認）"
        for (i = 1; i <= nr; i++) print "  - " r[i] "  …  " det[r[i]]
        print ""
      }
      if (nk > 0) {
        print "✓ 人が確認して「問題ない」としたファイル（" nk "件）"
        for (i = 1; i <= nk; i++) print "  - " k[i]
        print ""
      }
      if (nw == 0) print "✓ 要確認のファイルはありません。"
      else if (add == 1) print "→ ⚠ のファイルを .gitignore に足します（中身は開いていません）。"
      else print "→ Claude はこれらのファイルを開きません。人が中身を見て、.gitignore で除外するか、問題ないかを決めてください。"
      exit (nw > 0 ? 1 : 0)
    }' "$tmp"
  local rc=$?
  if [ "$add" = 1 ] && [ "$rc" = 1 ] && [ "$mode" = work ]; then
    local found=()
    while IFS= read -r a; do [ -n "$a" ] && found+=("$a"); done < "$wl"
    echo
    cmd_ignore "${found[@]}" && rc=0
    echo
    echo "※ 検索は書き方から推測しています。変わった書き方のパスワードや、個人情報の入ったファイルは漏れることがあります。"
  fi
  rm -f "$tmp" "$list" "$wl"
  return $rc
}

# ---------------------------------------------------------------- ignore

cmd_ignore() {   # 人が名前を挙げたファイル・フォルダを .gitignore の「★このサイト固有のもの」に足す（中身は開かない）
  if ! at_top; then echo "✗ サイトのフォルダで実行してください。"; return 2; fi
  [ -f .gitignore ] || { echo "✗ .gitignore がありません（run.sh template）。"; return 2; }
  [ $# -gt 0 ] || { echo "使い方: run.sh ignore <ファイル名・フォルダ名>..."; return 2; }
  local p add=() rc=0
  for p in "$@"; do
    p="${p//\\//}"; p="${p#./}"
    if [ ! -e "$p" ]; then
      echo "⚠ 見つからないので足しませんでした（名前の打ち間違いかも）: $p"; rc=1; continue
    fi
    [ -d "$p" ] && [ "${p%/}" = "$p" ] && p="$p/"
    if grep -qxF -- "$p" .gitignore; then
      echo "  すでに書かれています: $p"
    else
      add+=("$p")
    fi
  done
  if [ ${#add[@]} -gt 0 ]; then
    local tmp
    tmp="$(mktemp)"
    # 「パスワード・鍵」の見出しの手前（＝★の欄の最後）に入れる。見出しが無ければ末尾に足す
    # 足す行は環境変数で渡す（awk -v に改行入りの値を渡すと macOS の awk は
    # 「newline in string」で失敗するため。ENVIRON は gawk / mawk / macOS の awk で使える）
    if ! SITE_TO_REPO_ADD="$(printf '%s\n' "${add[@]}")" awk '
      BEGIN { n = split(ENVIRON["SITE_TO_REPO_ADD"], a, "\n") }
      /^[ \t]*$/ { blank++; next }                       # 空行はためておき、まとめて1行にする
      !done && /^# --- パスワード・鍵/ {
        if (last ~ /^#/) print ""                        # 前に足した行が続いていれば、空けずに続ける
        for (i = 1; i <= n; i++) if (a[i] != "") print a[i]
        print ""; print; blank = 0; done = 1; last = $0; next
      }
      { if (blank) print ""; blank = 0; print; last = $0 }
      END { if (!done) { print ""; for (i = 1; i <= n; i++) if (a[i] != "") print a[i] } }
    ' .gitignore > "$tmp" || [ ! -s "$tmp" ]; then
      rm -f "$tmp"
      echo "✗ .gitignore に書き込めませんでした（何も変えていません）。人が .gitignore を開いて次を書き足してください:"
      for p in "${add[@]}"; do echo "    $p"; done
      return 1
    fi
    cat "$tmp" > .gitignore
    rm -f "$tmp"
    # 「追加しました」は、実際に .gitignore に行があるのを確かめてから出す
    for p in "${add[@]}"; do
      if grep -qxF -- "$p" .gitignore; then
        echo "✓ .gitignore に追加: $p"
      else
        echo "✗ .gitignore に書けていません: $p → 人が .gitignore を開いて書き足してください"; rc=1
      fi
    done
  fi
  for p in "$@"; do
    p="${p//\\//}"; p="${p#./}"
    if [ ! -e "$p" ]; then
      :
    elif g check-ignore -q --no-index -- "$p"; then
      echo "  → 記録の対象から外れました: $p"
    else
      echo "⚠ まだ記録の対象になっています（すでに git add 済みなら、git rm -r --cached -q . のあと add し直す）: $p"; rc=1
    fi
  done
  echo "※ ファイルの中身は開いていません。"
  return $rc
}

# ---------------------------------------------------------------- unignore

cmd_unignore() {   # ignore / check --add で足した行を消す（人が「これは記録に入れたい」と言ったとき）
  if ! at_top; then echo "✗ サイトのフォルダで実行してください。"; return 2; fi
  [ -f .gitignore ] || { echo "✗ .gitignore がありません。"; return 2; }
  [ $# -gt 0 ] || { echo "使い方: run.sh unignore <パス>..."; return 2; }
  local p q tmp rc=0
  for p in "$@"; do
    p="${p//\\//}"; p="${p#./}"
    q="${p%/}"
    if grep -qxF -e "$q" -e "$q/" .gitignore; then
      tmp="$(mktemp)"
      awk -v a="$q" -v b="$q/" '$0 != a && $0 != b' .gitignore > "$tmp" && cat "$tmp" > .gitignore
      rm -f "$tmp"
      echo "✓ .gitignore から消しました: $p"
      if g check-ignore -q --no-index -- "$q"; then
        echo "⚠ ほかの行（*.csv などのひな形の行）でまだ除外されています: $p → 人が .gitignore を開いて確認してください"; rc=1
      else
        echo "  → 記録の対象に戻りました: $p"
      fi
    else
      echo "⚠ その名前の行は .gitignore にありません: $p"; rc=1
    fi
  done
  return $rc
}

# ---------------------------------------------------------------- ok

cmd_ok() {
  if ! at_top; then echo "✗ サイトのフォルダで実行してください。"; return 2; fi
  [ $# -gt 0 ] || { echo "使い方: run.sh ok <パス>..."; return 2; }
  local okf p
  okf="$(ok_file)"
  for p in "$@"; do
    p="${p#./}"
    grep -qxF -- "$p" "$okf" 2>/dev/null || printf '%s\n' "$p" >> "$okf"
    echo "✓ 人が確認済みとして記録: $p"
  done
}

# ---------------------------------------------------------------- remote

cmd_remote() {
  local url="${1:-}" slug code
  [ -n "$url" ] || { echo "使い方: run.sh remote <GitHub のリポジトリの URL>"; return 2; }
  case "$url" in
    https://github.com/*) slug="${url#https://github.com/}" ;;
    git@github.com:*)     slug="${url#git@github.com:}" ;;
    *) echo "⚠ GitHub の URL ではないようです: $url"; return 3 ;;
  esac
  slug="${slug%/}"; slug="${slug%.git}"
  case "$slug" in
    */*/*|"") echo "⚠ URL の形が想定と違います: $url（https://github.com/組織名/リポジトリ名 の形）"; return 3 ;;
  esac
  # ログインせずに見えるかを確かめる。見える（200）なら公開になっている
  code="$(curl -s -o /dev/null -w '%{http_code}' -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/$slug" 2>/dev/null)"
  case "$code" in
    200)
      echo "✗ このリポジトリは公開（Public）になっています: $slug"
      echo "  → GitHub の画面で Settings → 一番下の Danger Zone → Change visibility → Private に変えてください"
      return 1 ;;
    404)
      echo "✓ 外部からは見えません（非公開）: $slug"
      echo "  ※ まだ作っていない場合も同じ表示になります。作ってあることは GitHub の画面で確かめてください"
      return 0 ;;
    *)
      echo "⚠ 公開かどうかを確かめられませんでした（応答: ${code:-なし}）"
      echo "  → GitHub の画面で、リポジトリ名の横に「Private」と出ているか人が確かめてください"
      return 3 ;;
  esac
}

# ----------------------------------------------------------------

case "${1:-}" in
  preflight) shift; cmd_preflight "$@" ;;
  template)  shift; cmd_template "$@" ;;
  ignore)    shift; cmd_ignore "$@" ;;
  unignore)  shift; cmd_unignore "$@" ;;
  check)     shift; cmd_check "$@" ;;
  ok)        shift; cmd_ok "$@" ;;
  remote)    shift; cmd_remote "$@" ;;
  gh)        shift; cmd_gh "$@" ;;
  gh-install) shift; cmd_gh_install "$@" ;;
  gh-login)  shift; cmd_gh_login "$@" ;;
  create)    shift; cmd_create "$@" ;;
  *)
    echo "使い方: run.sh preflight | template | ignore <パス>... | unignore <パス>... | check [--add | --cached] | ok <パス>... | remote <URL> | gh | gh-install | gh-login | create <組織>/<名前>"
    exit 2 ;;
esac
