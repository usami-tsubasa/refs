# -*- coding: utf-8 -*-
# refs graph : ライブラリの文献どうしの関係を1枚の HTML で見えるようにする。
#   - 引用関係（矢印）: Crossref に登録された各論文の参考文献リストのうち、ライブラリにある論文
#   - 共通のタグ（点線）: note.md の「- タグ:」の行に同じ言葉がある論文どうし
# 取ってきた参考文献の DOI は papers/<キー>/cites.txt に保存し、2回目からはネットを使わない
require 'json'

module Refs
  module_function

  # Crossref の JSON から、参考文献の DOI（小文字）を取り出す
  def parse_references(json_text)
    refs = JSON.parse(json_text).dig('message', 'reference') || []
    refs.filter_map { |r| r['DOI']&.downcase }
  rescue JSON::ParserError
    []
  end

  # Crossref に論文の参考文献リストを問い合わせる。取れなければ nil
  def fetch_references(doi)
    out, _err, st = Open3.capture3('curl', '-sf', '-A', "refs/#{VERSION}",
                                   "https://api.crossref.org/works/#{doi}")
    st.success? ? parse_references(out) : nil
  end

  # 文献が引用している論文の DOI。cites.txt があればそれを使う（refresh: true なら取り直す）
  def cited_dois(entry, fetch: true, refresh: false)
    cache = File.join(entry[:dir], 'cites.txt')
    if File.exist?(cache) && !refresh
      return File.readlines(cache, chomp: true).reject { |l| l.start_with?('#') || l.empty? }
    end
    doi = entry[:fields]['doi'].to_s.downcase
    return [] if doi.empty? || !(fetch || refresh)

    dois = fetch_references(doi) or return []
    File.write(cache, "# Crossref から取った、この論文の参考文献の DOI（refs graph が作成）\n" + dois.map { "#{_1}\n" }.join)
    dois
  end

  # note.md の「- タグ: a, b、c」から ["a", "b", "c"]
  def note_tags(note)
    line = note.to_s.lines.find { |l| l.start_with?('- タグ:') } or return []
    line.sub('- タグ:', '').split(/[,、\s]+/).map(&:strip).reject(&:empty?)
  end

  # 画面に描くための点（文献）と線（関係）
  def graph_data(fetch: true, refresh: false)
    entries = all_entries
    by_doi = entries.to_h { |e| [e[:fields]['doi'].to_s.downcase, e[:key]] }.reject { |d, _| d.empty? }
    nodes = entries.map do |e|
      f = e[:fields]
      pdf = Dir.glob(File.join(e[:dir], '*.pdf')).first
      doi = f['doi'].to_s
      # 場所は graph.html（ライブラリの一番上）から見た相対パス。OneDrive の別の PC でも開ける
      { id: e[:key], year: f['year'].to_i, title: f['title'].to_s.gsub(/[{}]/, ''),
        author: f['author'].to_s.split(/\s+and\s+/).first.to_s, tags: note_tags(e[:note]),
        pdf: pdf && "papers/#{e[:key]}/#{File.basename(pdf)}",
        url: doi.empty? ? nil : "https://doi.org/#{doi}",
        note: "papers/#{e[:key]}/note.md" }
    end
    edges = []
    entries.each do |e|
      cited_dois(e, fetch: fetch, refresh: refresh).each do |d|
        to = by_doi[d]
        edges << { from: e[:key], to: to, kind: 'cites' } if to && to != e[:key]
      end
    end
    nodes.combination(2) do |a, b|
      (a[:tags] & b[:tags]).each { |t| edges << { from: a[:id], to: b[:id], kind: 'tag', label: t } }
    end
    { nodes: nodes, edges: edges.uniq }
  end

  # graph.html を書き出して、そのパスを返す
  def write_graph(path = File.join(home, 'graph.html'), fetch: true, refresh: false)
    if refresh then puts 'Crossref から参考文献リストを取り直しています…'
    elsif fetch then puts 'Crossref から参考文献リストを集めています（初回だけ時間がかかります）…'
    end
    data = graph_data(fetch: fetch, refresh: refresh)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, GRAPH_HTML.sub('__DATA__', JSON.generate(data).gsub('</', '<\/')))
    cites = data[:edges].count { |e| e[:kind] == 'cites' }
    puts "#{path} を作りました（文献 #{data[:nodes].size} 件、引用 #{cites} 本、共通タグ #{data[:edges].size - cites} 本）".green
    path
  end

  GRAPH_HTML = <<~'HTML'
    <!DOCTYPE html>
    <html lang="ja"><head><meta charset="utf-8"><title>refs graph</title>
    <style>
      body{margin:0;font-family:sans-serif;display:flex;height:100vh}
      svg{flex:1;background:#fafafa}
      #side{width:300px;padding:12px;border-left:1px solid #ddd;overflow-y:auto;overflow-x:hidden;font-size:14px;overflow-wrap:anywhere}
      .node circle{stroke:#333;stroke-width:1;cursor:grab}
      .node text{font-size:11px;pointer-events:none}
      .cites{stroke:#2a6;stroke-width:1.6}
      .tag{stroke:#c80;stroke-width:1.2;stroke-dasharray:4 3}
      .dim{opacity:.12}
      svg.panning{cursor:grabbing}
      .links a{display:inline-block;margin:2px 6px 2px 0;padding:3px 8px;border:1px solid #2a6;border-radius:4px;color:#2a6;text-decoration:none}
      .links a:hover{background:#2a6;color:#fff}
    </style></head><body>
    <svg id="g"><defs><marker id="arr" viewBox="0 0 10 10" refX="22" refY="5" markerWidth="7" markerHeight="7" orient="auto">
      <path d="M0,0L10,5L0,10z" fill="#2a6"/></marker></defs><g id="view"></g></svg>
    <div id="side"><h3>refs graph</h3>
      <p><span style="color:#2a6">━▶</span> 引用している（Crossref）<br><span style="color:#c80">┅┅</span> 共通のタグ（note.md）</p>
      <p>丸は文献（色は年、古いほど青）。<br>
      ・ホイールで拡大・縮小、何もないところをドラッグで移動<br>
      ・丸をドラッグで動かす、クリックで詳しく表示<br>
      ・<b>丸をダブルクリックで論文を開く</b>（PDF、なければ doi.org）</p>
      <p><a href="#" onclick="fit();return false">全体を表示</a></p><div id="info"></div></div>
    <script>
    const data = __DATA__;
    const svg = document.getElementById('g'), view = document.getElementById('view'), NS = 'http://www.w3.org/2000/svg';
    const esc = s => String(s).replace(/[&<>"]/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;'}[c]));
    const W = () => svg.clientWidth, H = () => svg.clientHeight;
    const years = data.nodes.map(n => n.year).filter(y => y > 0);
    const y0 = Math.min(...years), y1 = Math.max(...years);
    const color = y => { const t = y1 > y0 && y ? (y - y0) / (y1 - y0) : .5; return `hsl(${220 - 200 * t},65%,60%)`; };
    const byId = {};
    data.nodes.forEach((n, i) => { const a = 2 * Math.PI * i / data.nodes.length;
      Object.assign(n, {x: W()/2 + 200*Math.cos(a), y: H()/2 + 200*Math.sin(a), vx: 0, vy: 0}); byId[n.id] = n; });
    const el = (tag, attrs, parent = view) => { const e = document.createElementNS(NS, tag);
      for (const k in attrs) e.setAttribute(k, attrs[k]); parent.appendChild(e); return e; };
    data.edges.forEach(e => { e.line = el('line', {class: e.kind, 'marker-end': e.kind === 'cites' ? 'url(#arr)' : ''});
      if (e.label) { const t = el('title', {}, e.line); t.textContent = 'タグ: ' + e.label; } });
    data.nodes.forEach(n => { n.g = el('g', {class: 'node'});
      n.c = el('circle', {r: 9, fill: color(n.year)}, n.g); n.t = el('text', {x: 12, y: 4}, n.g);
      n.t.textContent = n.id.length > 20 ? n.id.slice(0, 18) + '…' : n.id; // 長い名前は省略（全部はマウスを乗せると出る）
      const tip = el('title', {}, n.g); tip.textContent = `${n.id}\n${n.title}（ダブルクリックで開く）`;
      n.g.addEventListener('mousedown', ev => { drag = n; ev.preventDefault(); ev.stopPropagation(); });
      n.g.addEventListener('click', () => show(n));
      n.g.addEventListener('dblclick', () => openPaper(n)); });
    // 論文を開く: PDF → doi.org → メモ の順
    function openPaper(n) { const href = n.pdf || n.url || n.note; if (href) window.open(href, '_blank'); }
    // 拡大・移動（k: 倍率, tx/ty: ずらし）
    let k = 1, tx = 0, ty = 0, drag = null, pan = null;
    const applyView = () => view.setAttribute('transform', `translate(${tx},${ty}) scale(${k})`);
    const toWorld = ev => { const r = svg.getBoundingClientRect();
      return {x: (ev.clientX - r.left - tx) / k, y: (ev.clientY - r.top - ty) / k}; };
    svg.addEventListener('wheel', ev => { ev.preventDefault(); const r = svg.getBoundingClientRect();
      const mx = ev.clientX - r.left, my = ev.clientY - r.top, f = ev.deltaY < 0 ? 1.15 : 1 / 1.15;
      const nk = Math.max(.2, Math.min(8, k * f)); tx = mx - (mx - tx) * nk / k; ty = my - (my - ty) * nk / k; k = nk;
      applyView(); }, {passive: false});
    svg.addEventListener('mousedown', ev => { pan = {x: ev.clientX - tx, y: ev.clientY - ty}; svg.classList.add('panning'); });
    svg.addEventListener('mousemove', ev => {
      if (drag) { const p = toWorld(ev); drag.x = p.x; drag.y = p.y; draw(); }
      else if (pan) { tx = ev.clientX - pan.x; ty = ev.clientY - pan.y; applyView(); } });
    window.addEventListener('mouseup', () => { drag = null; pan = null; svg.classList.remove('panning'); });
    function fit() { const xs = data.nodes.map(n => n.x), ys = data.nodes.map(n => n.y);
      const x0 = Math.min(...xs) - 20, x1 = Math.max(...xs) + 120, y0 = Math.min(...ys) - 20, y1 = Math.max(...ys) + 20;
      k = Math.min(W() / (x1 - x0), H() / (y1 - y0), 3); tx = (W() - (x1 + x0) * k) / 2; ty = (H() - (y1 + y0) * k) / 2;
      applyView(); }
    function show(n) {
      const rel = data.edges.filter(e => e.from === n.id || e.to === n.id);
      const near = new Set(rel.flatMap(e => [e.from, e.to])); near.add(n.id);
      data.nodes.forEach(m => m.g.classList.toggle('dim', !near.has(m.id)));
      data.edges.forEach(e => e.line.classList.toggle('dim', !rel.includes(e)));
      // 一覧の論文名はクリックでその論文へ移る
      const go = id => `<a href="#" onclick="jump('${esc(id)}');return false">${esc(id)}</a>`;
      const li = (k, f) => rel.filter(f).map(e => `<li>${k(e)}</li>`).join('') || '<li>なし</li>';
      const a = (href, label) => href ? `<a href="${esc(href)}" target="_blank">${label}</a>` : '';
      document.getElementById('info').innerHTML = `<h4>${esc(n.id)}</h4><p>${esc(n.title)}<br>${esc(n.author)} (${n.year || '?'})</p>
        <p class="links">${a(n.pdf, 'PDF を開く')}${a(n.url, 'doi.org で開く')}${a(n.note, 'メモ')}</p>
        <p>タグ: ${esc(n.tags.join(', ') || 'なし')}</p>
        <b>引用している</b><ul>${li(e => go(e.to), e => e.kind === 'cites' && e.from === n.id)}</ul>
        <b>引用されている</b><ul>${li(e => go(e.from), e => e.kind === 'cites' && e.to === n.id)}</ul>
        <b>共通タグ</b><ul>${li(e => go(e.from === n.id ? e.to : e.from) + '（' + esc(e.label) + '）', e => e.kind === 'tag')}</ul>
        <p><a href="#" onclick="reset();return false">すべて表示</a></p>`;
    }
    // 一覧から別の論文へ移る: その論文を選び、画面の中央に持ってくる
    function jump(id) { const n = byId[id]; if (!n) return; show(n);
      tx = W() / 2 - n.x * k; ty = H() / 2 - n.y * k; applyView(); }
    function reset() { document.querySelectorAll('.dim').forEach(x => x.classList.remove('dim')); }
    // 配置は開いたときに一度だけ計算して止める（ドラッグした丸だけが動く）
    function step() {
      const ns = data.nodes;
      for (const a of ns) for (const b of ns) { if (a === b) continue;
        const dx = a.x - b.x, dy = a.y - b.y, d2 = dx*dx + dy*dy + 1, f = 1800 / d2;
        a.vx += dx * f / Math.sqrt(d2); a.vy += dy * f / Math.sqrt(d2); }
      for (const e of data.edges) { const a = byId[e.from], b = byId[e.to];
        const dx = b.x - a.x, dy = b.y - a.y, d = Math.sqrt(dx*dx + dy*dy) + .01, f = (d - 120) * .01;
        a.vx += dx / d * f; a.vy += dy / d * f; b.vx -= dx / d * f; b.vy -= dy / d * f; }
      for (const n of ns) { n.vx += (W()/2 - n.x) * .002; n.vy += (H()/2 - n.y) * .002;
        n.x += n.vx; n.y += n.vy; n.vx *= .6; n.vy *= .6;
        n.x = Math.max(15, Math.min(W() - 90, n.x)); n.y = Math.max(15, Math.min(H() - 15, n.y)); }
    }
    function draw() {
      for (const n of data.nodes) n.g.setAttribute('transform', `translate(${n.x},${n.y})`);
      for (const e of data.edges) { const a = byId[e.from], b = byId[e.to];
        e.line.setAttribute('x1', a.x); e.line.setAttribute('y1', a.y); e.line.setAttribute('x2', b.x); e.line.setAttribute('y2', b.y); }
    }
    for (let i = 0; i < 500; i++) step();
    draw(); fit();
    </script></body></html>
  HTML
end
