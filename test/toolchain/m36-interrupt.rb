#!/usr/bin/env ruby

require "digest"
require "fileutils"
require "open3"
require "timeout"
require "tmpdir"

abort "usage: ruby test/toolchain/m36-interrupt.rb INSTALLED_AXIOM" unless ARGV.length == 1
axiom = File.realpath(ARGV.fetch(0))
fixture = File.expand_path("../../testdata/m36/package", __dir__)

Dir.mktmpdir("axiom-watch-interrupt-") do |directory|
  package = File.join(directory, "package")
  FileUtils.cp_r(fixture, package)
  source = File.join(package, "src/main.ax")
  output = File.join(directory, "watched.axb")
  changed_source = File.read(source).sub("return 41", "return 42")
  raise "watch fixture has no 41 result" if changed_source == File.read(source)

  Open3.popen3(axiom, "build", "--watch", "-o", output, package, chdir: directory) do |input, stdout, stderr, child|
    input.close
    trace = []
    begin
      Timeout.timeout(20) do
        loop do
          line = stderr.readline
          trace << line
          break if line.start_with?("watch: published ")
        end
        previous = Digest::SHA256.file(output).hexdigest
        File.write(source + ".new", changed_source)
        File.rename(source + ".new", source)
        loop do
          line = stderr.readline
          trace << line
          break if line.start_with?("watch: building ")
        end
        Process.kill("INT", child.pid)
        trace << stderr.read
        raise "watch returned #{child.value.exitstatus}" unless child.value.exitstatus == 130
        raise "interrupted rebuild replaced the artifact" unless Digest::SHA256.file(output).hexdigest == previous
        raise "watch left its reservation" if File.exist?(output + ".axiom-watch.lock")
        raise "unexpected watch stdout" unless stdout.read.empty?
      end
    rescue StandardError
      warn trace.join
      Process.kill("TERM", child.pid) if child.alive?
      raise
    end
  end
end

puts "PASS M36 SIGINT during rebuild retained the last-good artifact and cleared the reservation"
