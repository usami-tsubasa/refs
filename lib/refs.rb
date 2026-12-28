# -*- coding: utf-8 -*-
# 参考文献管理ツールの中身。コマンドの受け付けは lib/refs/cli.rb。
# 文献の置き場所（ライブラリ）は環境変数 REFS_HOME（なければ ~/refs_library）。
# 1つの文献 = <ライブラリ>/papers/<キー>/ の1フォルダ（ref.bib・note.md・PDF をまとめて置く）
require 'fileutils'
require 'open3'
require 'colorize'
require_relative 'refs/version'

module Refs
  class Error < StandardError; end

  # refs export で書き出す bib の1行目。これがない refs.bib は手で書いたものとみなして上書きしない
  EXPORT_HEADER = '% refs export で自動生成'
  # \cite{a,b} \citep[p.~3]{a} \nocite{*} など
  CITE = /\\(?:no)?cite[a-zA-Z]*\*?\s*(?:\[[^\]]*\]\s*)*\{([^}]*)\}/

  module_function

  def home
    File.expand_path(ENV['REFS_HOME'] || '~/refs_library')
  end

  def papers
    File.join(home, 'papers')
  end

  def bib_path
    File.join(home, 'refs.bib')
  end

  # D:\foo\bar.pdf のような Windows のパスを /mnt/d/foo/bar.pdf にする（WSL のとき）
  def local_path(path)
    path = path.to_s.strip.delete_prefix('"').delete_suffix('"')
    return path unless path.match?(%r{\A[A-Za-z]:[\\/]})
    out, _e, st = Open3.capture3('wslpath', '-u', path)
    st.success? ? out.strip : path
  rescue Errno::ENOENT # wslpath がない（WSL ではない）
    path
  end

  # ---- BibTeX の読み書き --------------------------------------------------

  # "@article{key, title={...}, ...}" を {type:, key:, fields: {"title"=>...}} にする。
  # 値の中の {Al} のような入れ子の波かっこにも対応する
  def parse_bib(text)
    m = text.match(/@(\w+)\s*\{\s*([^,\s]+)\s*,/) or return nil
    entry = { type: m[1].downcase, key: m[2], fields: {} }
    s = text[m.end(0)..]
    while (f = s.match(/\A[\s,]*(\w+)\s*=\s*/))
      name = f[1].downcase
      s = s[f.end(0)..]
      if s.start_with?('{')
        depth, i = 0, 0
        s.each_char.with_index do |c, j|
          depth += 1 if c == '{'
          depth -= 1 if c == '}'
          if depth.zero?
            i = j
            break
          end
        end
        value, s = s[1...i], s[(i + 1)..]
      elsif s.start_with?('"')
        i = s.index('"', 1)
        value, s = s[1...i], s[(i + 1)..]
      else # month=Nov のように、かっこなしの値
        value = s[/\A[^,}\s]+/]
        s = s[value.size..]
      end
      entry[:fields][name] = value.strip
    end
    entry
  end

  def to_bib(entry)
    lines = entry[:fields].map { |k, v| "  #{k} = {#{v}}" }
    "@#{entry[:type]}{#{entry[:key]},\n#{lines.join(",\n")}\n}\n"
  end

  # doi.org の BibTeX を pLaTeX で通る形に直す。
  # en ダッシュ → --、HTML の &amp; &lt; &gt; → 元の文字、むき出しの & → \&
  def tex_safe(value)
    value.gsub('–', '--').gsub('&lt;', '<').gsub('&gt;', '>').gsub('&amp;', '&')
         .gsub(/(?<!\\)&/) { '\\&' }
  end

  # ---- 文献の登録 ----------------------------------------------------------

  # doi.org に BibTeX を問い合わせる
  def fetch_bib(doi)
    out, _err, st = Open3.capture3('curl', '-sfL', '-H', 'Accept: application/x-bibtex',
                                   "https://doi.org/#{doi}")
    st.success? && out.include?('@') ? out : nil
  end

  # 例: Hohenberg1964Inhomogeneous（筆頭著者の姓 + 年 + タイトルの最初の単語）
  def make_key(fields)
    last = fields['author'].to_s.split(/\s+and\s+/).first.to_s
    last = last.include?(',') ? last.split(',').first : last.split.last.to_s
    stop = %w[a an the on of in for and to with by]
    word = fields['title'].to_s.gsub(/[{}]/, '').split.find { |w| !stop.include?(w.downcase) }.to_s.sub(/\A./, &:upcase)
    base = [last, fields['year'], word].join.gsub(/[^A-Za-z0-9]/, '')
    base = 'Ref' if base.empty?
    key, suffix = base, 'b'
    while Dir.exist?(File.join(papers, key)) # 同じキーがあれば b, c, … を付ける
      key = base + suffix
      suffix = suffix.succ
    end
    key
  end

  def all_entries
    Dir.glob(File.join(papers, '*', 'ref.bib')).sort.map do |f|
      e = parse_bib(File.read(f, encoding: 'UTF-8')) or next
      dir = File.dirname(f)
      note = File.join(dir, 'note.md')
      e.merge(dir: dir, note: File.exist?(note) ? File.read(note, encoding: 'UTF-8') : '')
    end.compact
  end

  def find_by_doi(doi)
    all_entries.find { |e| e[:fields]['doi'].to_s.casecmp?(doi) }
  end

  # DOI を登録して、作ったフォルダを返す（すでにあればそのフォルダ）
  def add(doi)
    doi = doi.to_s.strip.sub(%r{\Ahttps?://(dx\.)?doi\.org/}i, '')
    raise Error, 'DOI を指定してください。例: refs add 10.1103/PhysRev.136.B864' if doi.empty?
    if (e = find_by_doi(doi))
      puts "登録済みです: #{File.basename(e[:dir])}".yellow
      return e[:dir]
    end
    raw = fetch_bib(doi) or raise Error, "doi.org から情報を取れませんでした: #{doi}（DOIが正しいか、ネットにつながっているか確認）"
    entry = parse_bib(raw) or raise Error, 'BibTeX を読めませんでした'
    entry[:fields].transform_values! { |v| tex_safe(v) }
    entry[:fields]['doi'] = doi
    entry[:key] = make_key(entry[:fields])
    dir = File.join(papers, entry[:key])
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, 'ref.bib'), to_bib(entry))
    File.write(File.join(dir, 'note.md'), <<~MD)
      # #{entry[:fields]['title']}

      - 著者: #{entry[:fields]['author']}
      - 年: #{entry[:fields]['year']}　雑誌: #{entry[:fields]['journal']}
      - DOI: #{doi}
      - タグ:

      ## 要点

      ## 自分の研究との関係

    MD
    build_bib
    puts "登録しました: #{entry[:key]}".green
    puts "  LaTeX では \\cite{#{entry[:key]}}　メモ: #{File.join(dir, 'note.md')}"
    dir
  end

  # PDF の最初の2ページから DOI を探して登録し、PDF をそのフォルダにコピーする
  def add_pdf(path)
    path = local_path(path)
    raise Error, "PDF が見つかりません: #{path}" unless File.file?(path)
    text, _e, _s = Open3.capture3('pdftotext', '-l', '2', path, '-')
    doi = text[%r{10\.\d{4,9}/[^\s"<>]+}i].to_s.sub(/[.,;)\]]+\z/, '')
    if doi.empty?
      raise Error, 'PDF の中に DOI が見つかりませんでした。DOI を調べて refs add <DOI> で登録し、PDF は papers/<キー>/ に置いてください'
    end
    puts "PDF から DOI を見つけました: #{doi}"
    dir = add(doi)
    dest = File.join(dir, "#{File.basename(dir)}.pdf")
    if File.exist?(dest)
      puts "PDF はすでにあります: #{dest}".yellow
    else
      FileUtils.cp(path, dest)
      puts "PDF をコピーしました（元のファイルはそのまま残っています）: #{dest}"
    end
    dir
  end

  # ---- まとめる・探す ------------------------------------------------------

  # ライブラリ全体の refs.bib を作り直す
  def build_bib
    FileUtils.mkdir_p(home)
    entries = Dir.glob(File.join(papers, '*', 'ref.bib')).sort.map { |f| File.read(f, encoding: 'UTF-8') }
    File.write(bib_path, "% refs bib で自動生成。直接書き換えず、papers/<キー>/ref.bib を直すこと\n\n" + entries.join("\n"))
    entries.size
  end

  def show(e, hits = [])
    f = e[:fields]
    first = f['author'].to_s.split(/\s+and\s+/).first
    etal = f['author'].to_s.include?(' and ') ? ' ほか' : ''
    puts "#{e[:key].cyan}  #{f['year']}  #{first}#{etal}"
    puts "    #{f['title'].to_s.gsub(/[{}]/, '')}"
    hits.first(3).each { |l| puts "    メモ: #{l.strip}".light_black }
  end

  # 言葉をすべて含む文献を返す（大文字小文字は区別しない）。
  # 探す場所: タイトル・著者・年・雑誌・キー・note.md（タグやメモ）
  def search(words)
    words = words.map(&:strip).reject(&:empty?)
    raise Error, '探す言葉を指定してください。例: refs search grain boundary' if words.empty?
    found = all_entries.select do |e|
      hay = ([e[:key]] + e[:fields].values_at('title', 'author', 'year', 'journal') + [e[:note]]).join("\n").downcase
      words.all? { |w| hay.include?(w.downcase) }
    end
    found.each do |e|
      hits = e[:note].lines.reject { |l| l.start_with?('#', '- 著者', '- 年', '- DOI') }
                     .select { |l| words.any? { |w| l.downcase.include?(w.downcase) } }
      show(e, hits)
    end
    puts "#{found.size} 件".green
    found
  end

  def list
    es = all_entries.sort_by { |e| [e[:fields]['year'].to_s, e[:key]] }
    es.each { |e| show(e) }
    puts "#{es.size} 件".green
    es
  end

  # ---- 論文フォルダへの書き出し ------------------------------------------

  # フォルダの中の .tex（サブフォルダも）から \cite されているキーを集める。% 以降のコメントは無視
  def cited_keys(dir)
    Dir.glob(File.join(dir, '**', '*.tex')).sort.flat_map do |f|
      File.read(f, encoding: 'UTF-8').scrub.gsub(/(?<!\\)%.*$/, '').scan(CITE).flatten
    end.flat_map { |s| s.split(',') }.map(&:strip).reject(&:empty?).uniq
  end

  # 論文フォルダに、\cite している文献だけの refs.bib を書き出す。
  # LaTeX 側は \bibliography{refs} と書けばよい。書き出したファイルのパスを返す
  def export(dir = Dir.pwd)
    dir = local_path(dir)
    raise Error, "フォルダが見つかりません: #{dir}" unless Dir.exist?(dir)
    keys = cited_keys(dir)
    raise Error, "#{dir} の .tex に \\cite が見つかりませんでした" if keys.empty?
    out = File.join(dir, 'refs.bib')
    if File.exist?(out) && !File.read(out, encoding: 'UTF-8').scrub.start_with?(EXPORT_HEADER)
      raise Error, "#{out} は手で書いた bib のようなので上書きしません。名前を変えるか消してから、もう一度実行してください"
    end
    by_key = all_entries.to_h { |e| [e[:key], e] }
    chosen = keys.include?('*') ? by_key.values : keys.filter_map { |k| by_key[k] }
    missing = keys - by_key.keys - ['*']
    bibs = chosen.map { |e| File.read(File.join(e[:dir], 'ref.bib'), encoding: 'UTF-8') }
    File.write(out, "#{EXPORT_HEADER}（#{bibs.size} 件）。直接書き換えないこと\n\n" + bibs.join("\n"))
    puts "#{out} に #{bibs.size} 件を書き出しました".green
    missing.each { |k| puts "  ライブラリにないキー: #{k}（refs search で正しいキーを確認）".yellow }
    out
  end

  # PDF を開く（PDF がなければメモを開く）。WSL ならWindowsの既定のアプリで開く
  def open_pdf(key)
    dir = File.join(papers, key.to_s)
    raise Error, "その文献はありません: #{key}（refs list で確認）" if key.to_s.empty? || !Dir.exist?(dir)
    pdf = Dir.glob(File.join(dir, '*.pdf')).first
    target = File.realpath(pdf || File.join(dir, 'note.md'))
    puts 'PDF がないので note.md を開きます'.yellow unless pdf
    open_path(target)
  end

  # ファイルを既定のアプリで開く。WSL なら Windows 側のアプリで開く
  def open_path(target)
    win, _e, st = (Open3.capture3('wslpath', '-m', target) rescue [nil, nil, nil])
    if st&.success?
      system('explorer.exe', "file:#{win.strip}")
    else
      system(RUBY_PLATFORM.include?('darwin') ? 'open' : 'xdg-open', target)
    end
  end
end

require_relative 'refs/graph'
