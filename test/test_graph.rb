# -*- coding: utf-8 -*-
# refs graph（文献どうしの関係の可視化）のテスト。ネットにはつながない
require 'minitest/autorun'
require 'tmpdir'
require 'json'
require_relative '../lib/refs/cli'

class TestGraph < Minitest::Test
  def setup
    @tmp = Dir.mktmpdir
    @old_home = ENV['REFS_HOME']
    ENV['REFS_HOME'] = File.join(@tmp, 'library')
    @fetched = []
    fetched = @fetched
    # Crossref の代わり: A は B を引用している
    Refs.singleton_class.send(:remove_method, :fetch_references) if Refs.respond_to?(:fetch_references)
    Refs.define_singleton_method(:fetch_references) do |doi|
      fetched << doi
      doi == '10.1/a' ? ['10.1/b', '10.9/outside'] : []
    end
  end

  def teardown
    ENV['REFS_HOME'] = @old_home
    FileUtils.rm_rf(@tmp)
  end

  # ライブラリに文献を1つ置く（refs add と同じ形）
  def put(key, doi: nil, year: '2020', tags: '')
    dir = File.join(Refs.papers, key)
    FileUtils.mkdir_p(dir)
    fields = { 'title' => "Title of #{key}", 'author' => 'Smith, J.', 'year' => year }
    fields['doi'] = doi if doi
    File.write(File.join(dir, 'ref.bib'), Refs.to_bib(type: 'article', key: key, fields: fields))
    File.write(File.join(dir, 'note.md'), "# #{key}\n\n- タグ: #{tags}\n")
  end

  def test_parse_references_reads_dois_from_crossref_json
    json = { 'message' => { 'reference' => [{ 'DOI' => '10.1/ABC' }, { 'unstructured' => 'no doi' },
                                             { 'DOI' => '10.2/x' }] } }.to_json
    assert_equal ['10.1/abc', '10.2/x'], Refs.parse_references(json)
    assert_equal [], Refs.parse_references('{"message":{}}')
    assert_equal [], Refs.parse_references('not json')
  end

  def test_note_tags_splits_by_comma_and_space
    assert_equal %w[休憩 ゲーム 回復], Refs.note_tags("# t\n- タグ: 休憩, ゲーム、回復\n")
    assert_equal [], Refs.note_tags("# t\n- タグ:\n")
  end

  def test_cited_dois_are_cached_in_the_paper_folder
    put('A2020', doi: '10.1/A')
    e = Refs.all_entries.first
    assert_equal ['10.1/b', '10.9/outside'], Refs.cited_dois(e)
    assert_equal ['10.1/b', '10.9/outside'], Refs.cited_dois(e) # 2回目はファイルから
    assert_equal ['10.1/a'], @fetched
    assert File.exist?(File.join(e[:dir], 'cites.txt'))
  end

  def test_cited_dois_refresh_ignores_the_saved_file
    put('A2020', doi: '10.1/a')
    e = Refs.all_entries.first
    File.write(File.join(e[:dir], 'cites.txt'), "# old\n10.1/old\n")
    assert_equal ['10.1/old'], Refs.cited_dois(e)
    assert_equal ['10.1/b', '10.9/outside'], Refs.cited_dois(e, refresh: true)
    assert_equal ['10.1/b', '10.9/outside'], Refs.cited_dois(e) # 取り直した結果が保存されている
  end

  def test_cli_graph_writes_html_without_network_or_browser
    put('A2020', doi: '10.1/a')
    code = nil
    capture_io { code = Refs::CLI.run(%w[graph --no-fetch --no-open]) }
    assert_equal 0, code
    assert File.exist?(File.join(Refs.home, 'graph.html'))
    assert_empty @fetched
  end

  def test_cited_dois_without_fetch_or_doi_is_empty
    put('A2020', doi: '10.1/a')
    put('NoDoi2020')
    Refs.all_entries.each { |e| assert_equal [], Refs.cited_dois(e, fetch: false) }
    assert_empty @fetched
  end

  def test_graph_data_links_citations_inside_library_and_shared_tags
    put('A2020', doi: '10.1/a', tags: '休憩, ゲーム')
    put('B2010', doi: '10.1/b', year: '2010', tags: 'ゲーム')
    put('C2015', tags: '音楽')
    g = Refs.graph_data
    assert_equal %w[A2020 B2010 C2015], g[:nodes].map { |n| n[:id] }.sort
    assert_includes g[:edges], { from: 'A2020', to: 'B2010', kind: 'cites' }
    assert_includes g[:edges], { from: 'A2020', to: 'B2010', kind: 'tag', label: 'ゲーム' }
    refute(g[:edges].any? { |e| e[:to] == 'C2015' || e[:from] == 'C2015' })
  end

  # 丸から論文に飛べるように、graph.html から見た PDF・メモの場所と DOI の URL を持たせる
  def test_graph_nodes_know_where_the_paper_is
    put('A2020', doi: '10.1/a')
    put('NoDoi2020')
    File.write(File.join(Refs.papers, 'A2020', 'A2020.pdf'), '%PDF')
    a, b = Refs.graph_data(fetch: false)[:nodes].sort_by { |n| n[:id] }
    assert_equal 'papers/A2020/A2020.pdf', a[:pdf]
    assert_equal 'https://doi.org/10.1/a', a[:url]
    assert_equal 'papers/A2020/note.md', a[:note]
    assert_nil b[:pdf]
    assert_nil b[:url]
  end

  def test_write_graph_makes_a_self_contained_html
    put('A2020', doi: '10.1/a')
    put('B2010', doi: '10.1/b', year: '2010')
    path = nil
    capture_io { path = Refs.write_graph(File.join(@tmp, 'g.html')) }
    html = File.read(path)
    assert html.start_with?('<!DOCTYPE html>')
    assert_includes html, '"A2020"'
    assert_includes html, '"cites"'
    refute_includes html, '<script src=' # ネットがなくても開ける
  end
end
