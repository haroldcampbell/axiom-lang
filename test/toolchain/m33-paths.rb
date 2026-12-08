#!/usr/bin/env ruby

require "fileutils"
require "open3"
require "tmpdir"

abort "usage: ruby test/toolchain/m33-paths.rb INSTALLED_AXIOM" unless ARGV.length == 1
axiom = File.realpath(ARGV.fetch(0))
fixture = File.expand_path("../../testdata/m33/package", __dir__)

Dir.mktmpdir("axiom-build-paths-") do |directory|
  package = File.join(directory, "package with spaces")
  FileUtils.cp_r(fixture, package)
  alias_path = File.join(directory, "package alias")
  File.symlink(package, alias_path)
  output = File.join(package, "out.axb")
  [File.realpath(package), alias_path].each do |input|
    stdout, stderr, status = Open3.capture3(axiom, "build", input, chdir: package)
    raise "expected out.axb for #{input.inspect}: #{stderr}" unless status.success? && stdout.empty? && File.file?(output)
    File.unlink(output)
  end

  stdout, stderr, status = Open3.capture3(axiom, "build", alias_path, chdir: directory)
  named_output = File.join(directory, "package with spaces.axb")
  raise "named package alias used the wrong basename: #{stderr}" unless status.success? &&
    stdout.empty? && File.file?(named_output) && !File.exist?(alias_path + ".axb")

  stdout, stderr, status = Open3.capture3(axiom, "build", ".", chdir: package)
  raise "build failed: #{stderr}" unless status.success? && stdout.empty?
  original = File.binread(output)
  symlink = File.join(package, "occupied.axb")
  File.symlink(output, symlink)
  stdout, stderr, status = Open3.capture3(axiom, "build", "-o", symlink, ".", chdir: package)
  raise "occupied symlink check failed: #{stderr}" unless status.exitstatus == 2 && stdout.empty? &&
    stderr.include?("occupied.axb") && File.symlink?(symlink) && File.readlink(symlink) == output &&
    File.binread(output) == original
end

puts "PASS M33 absolute current-directory aliases and occupied symlink preservation"
