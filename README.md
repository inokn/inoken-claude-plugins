# inoken-claude-plugins

[inoken.ai](https://inoken.ai) が公開している [Claude Code](https://code.claude.com) 用プラグインの marketplace です。

| プラグイン | できること | 対応OS |
|---|---|---|
| [`illustrator-to-html`](plugins/illustrator-to-html/skills/illustrator-to-html/README.md) | Illustrator のカンプ（`.ai`）から実測値を取り出して HTML/CSS を実装し、ブラウザでレンダリングしてカンプとのズレを数値（Δy/Δx）で照合する | Windows / macOS |
| [`php-upgrade`](plugins/php-upgrade/skills/php-upgrade/README.md) | 手元に持ってきた PHP サイト（WordPress 含む）を、脆弱性の修正が入った PHP へ上げられるか点検し、自作コードを直して、アップロード一覧・元ファイル・作業票を出す（サーバーには接続しない） | Windows / macOS / Linux |
| [`site-git`](plugins/site-git/skills/site-to-repo/SKILL.md) | 運用中のサイトのフォルダを、パスワードや個人情報を Claude に見せずに GitHub の非公開リポジトリにする。そのあとの日々の操作（最新にする・記録して上げる・ブランチとプルリクエスト・コンフリクト・戻す・本番に上げるファイルの一覧）を日本語の指示で行う（サーバーには接続しない） | Windows / macOS / Linux |

## 組織に一括で配る（Claude Team / Enterprise）

組織の Owner が claude.ai の **Organization settings > Claude Code > Managed settings** に次の JSON を追加すると、
組織のアカウントで Claude Code にログインしている全員に、次回起動時から自動で入ります。
メンバーに GitHub アカウントは不要です（PC に git があれば足ります。Windows 版 Claude Code が使う Git for Windows で可）。

```json
{
  "extraKnownMarketplaces": {
    "inoken-ai": {
      "source": { "source": "git", "url": "https://github.com/inokn/inoken-claude-plugins.git" },
      "autoUpdate": true
    }
  },
  "enabledPlugins": {
    "illustrator-to-html@inoken-ai": true,
    "php-upgrade@inoken-ai": true,
    "site-git@inoken-ai": true
  }
}
```

- `enabledPlugins` に書いたプラグインだけが入ります。使わないものは行ごと消してください
- php-upgrade を使う場合は、パスワードのファイルを読めなくする `permissions.deny` もあわせて設定してください（[プラグインの README](plugins/php-upgrade/skills/php-upgrade/README.md#パスワードの扱い2段構え)）
- すでに Managed settings に設定がある場合は、上のキーをその JSON に足してください（丸ごと置き換えると既存の設定が消えます）
- `autoUpdate: true` で、このリポジトリの更新が自動で各 PC に届きます
- 届いたかは、各 PC で Claude Code を起動して `/plugin` を開くと確認できます

## 個人で入れる

Claude Code で:

```
/plugin marketplace add https://github.com/inokn/inoken-claude-plugins.git
/plugin install illustrator-to-html@inoken-ai
/plugin install php-upgrade@inoken-ai
/plugin install site-git@inoken-ai
```

## 入れたあと（illustrator-to-html）

各 PC で一度だけ、Claude Code に「illustrator-to-html の環境チェックをして」と頼んでください。
足りないもの（Node.js / Python / ブラウザ用パッケージ）があれば、入れ方を案内します。
詳しくは [プラグインの README](plugins/illustrator-to-html/skills/illustrator-to-html/README.md) を参照してください。

## 入れたあと（php-upgrade）

各 PC で一度だけ、Claude Code に「php-upgrade の環境チェックをして」と頼んでください（PHP が無ければ入れ方を案内します）。
そのあとは、FTP でダウンロードしたサイトのフォルダで「このサイトのPHP移行チェックをして。今のPHPは 8.0.30」のように頼みます。
詳しくは [プラグインの README](plugins/php-upgrade/skills/php-upgrade/README.md) を参照してください。

## 入れたあと（site-git）

PC に git があれば、追加の準備はいりません（Windows は Git for Windows）。GitHub のアカウントと、サイトを置く組織を用意しておいてください。

リポジトリの作成まで Claude に任せたい場合は、[GitHub CLI（gh）](https://cli.github.com/)を使います。Claude に「gh を入れてログインして」と頼むと、入れ方の案内（Windows は winget、macOS は Homebrew）と、ブラウザでのログイン（コードを入れて承認。PC ごとに1回）まで進めます。gh が無いときは、リポジトリだけ人がブラウザで作ります。

組織の設定（Settings → Member privileges）で、次をしておくと安全です。

- メンバーがリポジトリの公開・非公開を変えられる設定をオフにする
- 有料プラン（GitHub Team など）の組織なら、Repository creation を **Private だけ**にする（無料プランの組織ではこの設定はできません。site-git は非公開でしか作らないので、Claude 経由なら公開にはなりません）

- まだ Git で管理していないサイト: FTP でダウンロードしたサイトのフォルダで「このサイトをリポジトリにして」と頼みます。Claude はファイルの中身を開かずに検索し、パスワードや個人情報がありそうなファイルを除外したうえで、「これ以外に除外したいものはないか」を人に確かめてから GitHub に上げます
- リポジトリになったサイト: 「最新にして」「変更を記録して、GitHub に上げて」「1つ前の状態に戻して」「本番に上げるファイルを教えて」のように頼みます
- 本番への反映（FTP）は、これまでどおり人が行います。`.git` フォルダはサーバーに上げないでください（FTP ソフトの除外設定に入れてください）

詳しくは [site-to-repo](plugins/site-git/skills/site-to-repo/SKILL.md) と [git-daily](plugins/site-git/skills/git-daily/SKILL.md) を参照してください。

## ライセンス

[MIT](LICENSE)
