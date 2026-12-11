#!/usr/bin/env ruby

require "fileutils"
require "open3"
require "tmpdir"
require "timeout"

abort "usage: ruby test/toolchain/m33-paths.rb INSTALLED_AXIOM" unless ARGV.length == 1
axiom = File.realpath(ARGV.fetch(0))
fixture = File.expand_path("../../testdata/m33/package", __dir__)

Dir.mktmpdir("axiom-build-paths-") do |directory|
  package = File.join(directory, "package with spaces")
  FileUtils.cp_r(fixture, package)
  alias_path = File.join(directory, "package alias")
  File.symlink(package, alias_path)
  output = File.join(package, "build", "out.axb")
  [File.realpath(package), alias_path].each do |input|
    stdout, stderr, status = Open3.capture3(axiom, "build", input, chdir: package)
    raise "expected out.axb for #{input.inspect}: #{stderr}" unless status.success? && stdout.empty? && File.file?(output)
    File.unlink(output)
  end

  stdout, stderr, status = Open3.capture3(axiom, "build", alias_path, chdir: directory)
  named_output = File.join(directory, "build", "package with spaces.axb")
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

  source = File.join(package, "src", "main.ax")
  source_bytes = File.binread(source)
  hard_link = File.join(package, "build", "input.axb")
  File.link(source, hard_link)
  _, stderr, status = Open3.capture3(axiom, "build", "-o", hard_link, ".", chdir: package)
  raise "source hard link was eligible: #{stderr}" unless status.exitstatus == 2 &&
    File.identical?(source, hard_link) && File.binread(source) == source_bytes
  File.unlink(hard_link)

  # The pause starts after staging and stamping, before the one rename that
  # commits both the artifact and its ownership. Interrupt only this child.
  File.write(source, "module main\nfn main() -> i32 { return 43 }\n")
  Open3.popen3({"AXIOM_TEST_MANAGED_PUBLISH" => "pause"}, axiom, "build", ".", chdir: package) do |input, _stdout, errors, process|
    input.close
    begin
      marker = Timeout.timeout(8) { errors.gets }
      raise "managed publisher reached no precommit marker: #{marker.inspect}" unless marker&.include?("before managed commit")
      raise "prior artifact changed before commit" unless File.binread(output) == original
      Process.kill("INT", process.pid)
      status = Timeout.timeout(8) { process.value }
      raise "expected interrupt 130, got #{status.inspect}" unless status.exitstatus == 130
    ensure
      if process.alive?
        Process.kill("KILL", process.pid)
        process.join
      end
    end
  end
  raise "interrupt left stage or changed output" unless File.binread(output) == original &&
    Dir.glob(File.join(package, "build", ".axiom-stage-*")).empty?
  _, stderr, status = Open3.capture3(axiom, "build", ".", chdir: package)
  raise "retry failed: #{stderr}" unless status.success?
  stdout, stderr, status = Open3.capture3(axiom, "run", output, chdir: package)
  raise "retry did not publish 43: #{stderr}" unless status.success? && stdout == "43\n"

  modification = File.mtime(output)
  File.open(output, "r+b") do |artifact|
    artifact.seek(-1, IO::SEEK_END)
    artifact.write("!")
  end
  File.utime(File.atime(output), modification, output)
  changed = File.binread(output)
  _, stderr, status = Open3.capture3(axiom, "build", ".", chdir: package)
  raise "changed bytes remained eligible: #{stderr}" unless status.exitstatus == 2 &&
    File.binread(output) == changed

  foreign = File.join(directory, "foreign")
  Dir.mkdir(foreign)
  File.rename(File.join(package, "build"), File.join(package, "saved-build"))
  File.symlink(foreign, File.join(package, "build"))
  _, stderr, status = Open3.capture3(axiom, "build", ".", chdir: package)
  raise "symlink substituted for managed directory: #{stderr}" unless status.exitstatus == 2 &&
    File.symlink?(File.join(package, "build")) && Dir.children(foreign).empty?
end

puts "PASS M33 path aliases, links, managed interruption and retry"
