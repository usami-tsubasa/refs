require_relative 'lib/refs/version'

Gem::Specification.new do |s|
  s.name        = 'refs'
  s.version     = Refs::VERSION
  s.summary     = 'DOI と PDF から参考文献を集めて、探して、LaTeX で使うツール'
  s.description = 'DOI か PDF を渡すと BibTeX とメモを1文献1フォルダで保存し、全文検索と、論文フォルダへの \cite した文献だけの bib 書き出しができる'
  s.authors     = ['usami-tsubasa']
  s.license     = 'MIT'
  s.homepage    = 'https://github.com/usami-tsubasa/refs'
  s.required_ruby_version = '>= 3.0'
  s.files       = Dir['lib/**/*.rb', 'exe/*', 'README.md']
  s.bindir      = 'exe'
  s.executables = ['refs']
  s.add_dependency 'colorize', '>= 0.8'
end
