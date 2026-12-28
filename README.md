# refs — DOI と PDF から参考文献を集めて、探して、LaTeX で使う

論文を書いていると、読んだ論文の PDF・BibTeX・メモがばらばらになり、「あの論文どれだっけ」と探す時間がかかる。
`refs` は、**DOI か PDF を1つ渡すだけ**で、BibTeX・メモ・PDF を1文献1フォルダにまとめて保存し、
タイトル・著者・年・自分のメモから探せるようにする。論文を書くときは、`\cite` した文献だけの `refs.bib` を論文フォルダに書き出す。

```
$ refs add ~/Downloads/kohn_sham.pdf        # PDF の中の DOI を読んで登録（PDF もコピー）
PDF から DOI を見つけました: 10.1103/PhysRev.140.A1133
登録しました: Kohn1965SelfConsistent
  LaTeX では \cite{Kohn1965SelfConsistent}　メモ: …/papers/Kohn1965SelfConsistent/note.md

$ refs search kohn 1965                     # 言葉を並べると、全部を含むものだけ
Kohn1965SelfConsistent  1965  Kohn, W. ほか
    Self-Consistent Equations Including Exchange and Correlation Effects
1 件

$ cd 論文のフォルダ && refs export          # \cite した文献だけを ./refs.bib に
```

## コマンド

| コマンド | すること |
|---|---|
| `refs add <DOI か PDF>…` | 登録する。DOI は `10.xxxx/…` でも `https://doi.org/…` でもよい。PDF は最初の2ページから DOI を読む。同じ DOI は二重に登録しない |
| `refs search <言葉…>` | キー・タイトル・著者・年・雑誌・`note.md` から探す（大文字小文字は区別しない）。メモで当たった行も表示する |
| `refs list` | 一覧（年の順） |
| `refs open <キー>` | PDF を開く（PDF がなければ `note.md`） |
| `refs export [フォルダ]` | フォルダの中の `.tex`（サブフォルダも）の `\cite{}` `\citep[…]{}` `\nocite{}` などを読み、その文献だけを `refs.bib` に書き出す。`\nocite{*}` なら全部。ライブラリにないキーは知らせる |
| `refs graph` | 文献どうしの関係を `graph.html` にしてブラウザで開く。矢印＝引用している（Crossref の参考文献リストから。結果は `papers/<キー>/cites.txt` に保存）、点線＝`note.md` の「- タグ:」に同じ言葉がある。ホイールで拡大、クリックで関係を強調、ダブルクリックで論文（PDF か doi.org）を開く。`--no-fetch` でネットを使わない、`--refresh` で引用関係を取り直す |
| `refs bib` | ライブラリ全体の `refs.bib` を作り直す |
| `refs where` | ライブラリの場所を表示する |

Windows のパス（`D:\…\paper.pdf`）をそのまま渡しても、WSL では `wslpath` で読み替える。

## ライブラリの形

ツールのコードと文献（PDF を含む）は分けて置く。場所は環境変数 `REFS_HOME`（なければ `~/refs_library`）。

```
$REFS_HOME/
├── refs.bib                       # 全文献をまとめたもの（自動生成）
└── papers/
    └── Kohn1965SelfConsistent/    # キー = 筆頭著者の姓 + 年 + タイトルの最初の単語
        ├── ref.bib                # doi.org から取った BibTeX
        ├── note.md                # タグ・要点・自分の研究との関係を書くメモ（検索の対象）
        └── Kohn1965SelfConsistent.pdf
```

すべてふつうのテキストとフォルダなので、エディタで直せて、git や OneDrive でそのまま管理できる。
BibTeX の en ダッシュ（`–`）は、pLaTeX で通るように `--` に直して保存する。

## LaTeX での使い方

```latex
\bibliographystyle{junsrt}
\bibliography{refs}   % refs export で書き出した ./refs.bib
```

`refs export` → `platex` → `pbibtex` → `platex` ×2。書き出した `refs.bib` は論文フォルダの中にあるので、
Windows の TeX Live、Overleaf、共著者の環境でもそのまま使える。
手で書いた `refs.bib`（1行目が `% refs export で自動生成` でないもの）は上書きしない。

## インストール

必要なもの: Ruby 3.0 以上、`curl`、`pdftotext`（poppler-utils。PDF から登録するときだけ）

```bash
git clone git@github.com:usami-tsubasa/refs.git
cd refs
rake install                                 # テストをしてから gem を作って入れる
echo 'export REFS_HOME="$HOME/refs_library"' >> ~/.bashrc   # 置き場所を変えるとき
```

## テスト

```bash
rake test
```

doi.org には接続せず、BibTeX の読み書き、キーの付け方、二重登録の検出、検索、`\cite` の読み取り、書き出し、手書き bib を守ることを確かめる。
