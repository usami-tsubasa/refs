# -*- coding: utf-8 -*-
# 開発用。rake でテスト、rake install で gem にしてインストールする
require 'rake/testtask'
require_relative 'lib/refs/version'

Rake::TestTask.new(:test) do |t|
  t.libs << 'lib'
  t.test_files = FileList['test/test_*.rb']
end

task default: :test

desc 'gem を作って、自分のユーザーにインストールする'
task install: :test do
  sh 'gem build refs.gemspec'
  sh "gem install --user-install refs-#{Refs::VERSION}.gem"
end
