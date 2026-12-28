# -*- coding: utf-8 -*-
# rake test で実行。ネットにはつながず、doi.org の代わりに FAKE_BIB を返す
require 'minitest/autorun'
require 'tmpdir'
require_relative '../lib/refs/cli'

FAKE_BIB = <<~BIB
  @article{Hohenberg_1964, title={Inhomogeneous Electron Gas}, volume={136},
  DOI={10.1103/physrev.136.b864}, journal={Physical Review}, author={Hohenberg, P. and Kohn, W.},
  year={1964}, month=nov, pages={B864–B871} }
BIB
Refs.singleton_class.send(:remove_method, :fetch_bib)
Refs.define_singleton_method(:fetch_bib) { |_doi| FAKE_BIB }

class TestRefs < Minitest::Test
  def setup
    @tmp = Dir.mktmpdir
    @old_home = ENV['REFS_HOME']
    ENV['REFS_HOME'] = File.join(@tmp, 'library')
  end

  def teardown
    ENV['REFS_HOME'] = @old_home
    FileUtils.rm_rf(@tmp)
  end

  def add_quietly(doi = '10.1103/PhysRev.136.B864')
    out = nil
    capture_io { out = Refs.add(doi) }
    out
  end

  def test_parse_bib_reads_nested_braces_and_bare_values
    e = Refs.parse_bib('@Article{k1, title={The {Al} grain}, month=nov, note="x"}')
    assert_equal 'article', e[:type]
    assert_equal 'k1', e[:key]
    assert_equal 'The {Al} grain', e[:fields]['title']
    assert_equal 'nov', e[:fields]['month']
    assert_equal 'x', e[:fields]['note']
  end

  def test_parse_and_to_bib_round_trip
    e = Refs.parse_bib(FAKE_BIB)
    assert_equal e, Refs.parse_bib(Refs.to_bib(e))
  end

  def test_make_key_uses_author_year_and_first_word
    assert_equal 'Kohn1965SelfConsistent',
                 Refs.make_key('author' => 'Kohn, W. and Sham, L. J.', 'year' => '1965',
                               'title' => 'Self-Consistent Equations')
    assert_equal 'Smith2020Grain', Refs.make_key('author' => 'John Smith', 'year' => '2020',
                                                 'title' => 'The grain boundary')
  end

  def test_make_key_adds_suffix_when_taken
    f = { 'author' => 'Smith, J.', 'year' => '2020', 'title' => 'Grain' }
    FileUtils.mkdir_p(File.join(Refs.papers, 'Smith2020Grain'))
    FileUtils.mkdir_p(File.join(Refs.papers, 'Smith2020Grainb'))
    assert_equal 'Smith2020Grainc', Refs.make_key(f)
  end

  def test_add_makes_folder_bib_and_note
    dir = add_quietly
    assert_equal 'Hohenberg1964Inhomogeneous', File.basename(dir)
    bib = File.read(File.join(dir, 'ref.bib'))
    assert_includes bib, 'B864--B871' # en ダッシュは -- に直す
    assert_includes bib, '10.1103/PhysRev.136.B864'
    assert File.exist?(File.join(dir, 'note.md'))
    assert_includes File.read(Refs.bib_path), '@article{Hohenberg1964Inhomogeneous,'
  end

  # doi.org は雑誌名を "Quality &amp; Quantity" のように HTML の書き方で返すことがある。
  # そのままだと pLaTeX が & で止まるので、\& に直して保存する
  def test_tex_safe_fixes_html_entities_and_ampersand
    assert_equal 'Quality \& Quantity', Refs.tex_safe('Quality &amp; Quantity')
    assert_equal 'A \& B', Refs.tex_safe('A & B')
    assert_equal 'A \& B', Refs.tex_safe('A \& B') # すでに \& ならそのまま
    assert_equal 'x < y > z', Refs.tex_safe('x &lt; y &gt; z')
    assert_equal 'B864--B871', Refs.tex_safe('B864–B871')
  end

  def test_add_twice_is_detected_even_as_url
    first = add_quietly
    out, = capture_io { assert_equal first, Refs.add('https://doi.org/10.1103/physrev.136.b864') }
    assert_includes out, '登録済み'
    assert_equal 1, Refs.all_entries.size
  end

  def test_search_needs_all_words_and_reads_note
    dir = add_quietly
    File.write(File.join(dir, 'note.md'), "- タグ: DFT, 交換相関\n")
    capture_io do
      assert_equal 1, Refs.search(['kohn']).size
      assert_equal 1, Refs.search(%w[KOHN 1964]).size
      assert_equal 0, Refs.search(%w[kohn 1999]).size
      assert_equal 1, Refs.search(['交換相関']).size
    end
    assert_raises(Refs::Error) { Refs.search(['  ']) }
  end

  def test_cited_keys_handles_options_lists_and_comments
    paper = File.join(@tmp, 'paper')
    FileUtils.mkdir_p(File.join(paper, 'chap'))
    File.write(File.join(paper, 'main.tex'), "\\cite{A, B} \\citep[p.~3]{C}\n% \\cite{Hidden}\n50\\% \\nocite{D}")
    File.write(File.join(paper, 'chap', 'intro.tex'), '\citet*{A,E}')
    assert_equal %w[A B C D E].sort, Refs.cited_keys(paper).sort
  end

  def test_export_writes_only_cited_entries
    add_quietly
    paper = File.join(@tmp, 'paper')
    FileUtils.mkdir_p(paper)
    File.write(File.join(paper, 'main.tex'), '\cite{Hohenberg1964Inhomogeneous,Nobody2000}')
    out, = capture_io { Refs.export(paper) }
    bib = File.read(File.join(paper, 'refs.bib'))
    assert bib.start_with?(Refs::EXPORT_HEADER)
    assert_includes bib, '@article{Hohenberg1964Inhomogeneous,'
    assert_includes out, 'Nobody2000' # ライブラリにないキーを知らせる
    capture_io { Refs.export(paper) } # 自分で書き出したものは上書きしてよい
  end

  def test_export_does_not_overwrite_handwritten_bib
    paper = File.join(@tmp, 'paper')
    FileUtils.mkdir_p(paper)
    File.write(File.join(paper, 'main.tex'), '\cite{X}')
    File.write(File.join(paper, 'refs.bib'), "@book{X, title={mine}}\n")
    assert_raises(Refs::Error) { Refs.export(paper) }
    assert_includes File.read(File.join(paper, 'refs.bib')), 'mine'
  end

  def test_cli_returns_1_and_message_on_error
    _out, err = capture_io { assert_equal 1, Refs::CLI.run(%w[open NoSuchKey]) }
    assert_includes err, 'NoSuchKey'
    capture_io { assert_equal 0, Refs::CLI.run(%w[help]) }
  end
end
