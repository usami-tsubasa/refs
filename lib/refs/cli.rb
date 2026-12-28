# -*- coding: utf-8 -*-
# refs コマンドの受け付け。refs <コマンド> [引数…]
require_relative '../refs'

module Refs
  module CLI
    HELP = <<~TXT
      refs #{VERSION} : DOI と PDF から参考文献を集めて、探して、LaTeX で使うツール

        refs add <DOI か PDF>   文献を登録する（PDF なら中の DOI を読み、PDF もコピーする）
        refs search <言葉…>     タイトル・著者・年・雑誌・メモから探す（言葉を並べると全部を含むもの）
        refs list               登録した文献の一覧（年の順）
        refs open <キー>        PDF を開く（PDF がなければメモを開く）
        refs export [フォルダ]  論文フォルダの .tex で \\cite した文献だけを refs.bib に書き出す
        refs graph              文献どうしの関係（引用・共通タグ）を graph.html にしてブラウザで開く
                                  --no-fetch ネットを使わない / --refresh 引用関係を取り直す / --no-open 開かない
        refs bib                ライブラリ全体の refs.bib を作り直す
        refs where              ライブラリの場所を表示する

      ライブラリの場所: %s（環境変数 REFS_HOME で変えられる）
    TXT

    module_function

    def run(argv)
      cmd, *args = argv
      case cmd
      when 'add'
        raise Error, 'DOI か PDF を指定してください。例: refs add 10.1103/PhysRev.136.B864' if args.empty?
        args.each do |a|
          File.file?(Refs.local_path(a)) || a.downcase.end_with?('.pdf') ? Refs.add_pdf(a) : Refs.add(a)
        end
      when 'search', 's' then Refs.search(args)
      when 'list', 'ls'  then Refs.list
      when 'open'        then Refs.open_pdf(args.first)
      when 'export'      then Refs.export(args.first || Dir.pwd)
      when 'graph'
        path = Refs.write_graph(fetch: !args.include?('--no-fetch'), refresh: args.include?('--refresh'))
        Refs.open_path(path) unless args.include?('--no-open')
      when 'bib'         then puts "#{Refs.bib_path} を作りました（#{Refs.build_bib} 件）"
      when 'where'       then puts Refs.home
      when nil, 'help', '-h', '--help' then puts format(HELP, Refs.home)
      when 'version', '-v', '--version' then puts VERSION
      else raise Error, "知らないコマンドです: #{cmd}（refs help で一覧）"
      end
      0
    rescue Error => e
      warn e.message.red
      1
    end
  end
end
