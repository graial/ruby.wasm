# frozen_string_literal: true

require "open3"

module RubyWasm
  module ReleaseBundle
    class BuildSummary
      NAME = /\A(?<version>[^-]+)-(?<target>.+)-(?<profile>[^-]+)\z/
      ENV_KEYS = %w[RUBY_WASM_ADDITIONAL_EXTS RUBY_WASM_OPENSSL_VERSION RUBY_WASM_OPENSSL_SHA256].freeze

      attr_reader :rows

      def initialize(rows)
        @rows = rows
      end

      # Reads the facts from a checkout after `rake build:<name>`.
      def self.gather(checkout, build_name, commit, env)
        match = NAME.match(build_name)
        rows = [["Build", build_name], ["Commit built", commit]]
        unless match
          rows << ["Build name", "not <version>-<triple>-<profile>"]
          return new(rows)
        end
        tree = File.join(checkout, "build", match[:target], "ruby-#{build_name}")
        rbconfig = Dir.glob(File.join(tree, "**", "usr", "local", "lib", "ruby", "*", "*", "rbconfig.rb")).min
        rows.concat(rbconfig_rows(rbconfig ? File.read(rbconfig) : nil))
        rows << ["Ruby source revision", source_revision(File.join(checkout, "build", "checkouts", match[:version]))]
        sdks = Dir.glob(File.join(checkout, "build", "toolchain", "wasi-sdk-*")).map { |d| File.basename(d) }.sort
        rows << ["wasi-sdk", sdks.empty? ? "none found" : sdks.join(", ")]
        ENV_KEYS.each { |k| rows << [k, env[k].to_s.empty? ? "unset" : env[k]] }
        new(rows)
      end

      # The Ruby version and patchlevel, read from rbconfig.rb's text, where
      # they are CONFIG["MAJOR"], ["MINOR"], ["TEENY"] and ["PATCHLEVEL"].
      def self.rbconfig_rows(text)
        return [["rbconfig.rb", "not found in the Build tree"]] if text.nil?
        read = ->(key) { text[/CONFIG\["#{key}"\] = "([^"]*)"/, 1] }
        parts = %w[MAJOR MINOR TEENY].map(&read)
        version = parts.all? ? parts.join(".") : "not stated"
        [["Ruby", version], ["Ruby patchlevel", read.call("PATCHLEVEL") || "not stated"]]
      end

      # The commit a git source checkout is at, or why there is none.
      def self.source_revision(dir)
        return "no checkout at #{dir}" unless File.directory?(dir)
        return "not a git checkout (a tarball source)" unless File.exist?(File.join(dir, ".git"))
        out, st = Open3.capture2("git", "-C", dir, "rev-parse", "HEAD")
        st.success? ? out.strip : "git rev-parse failed"
      end

      def to_markdown
        lines = ["### #{@rows.first[1]}", "", "| | |", "| --- | --- |"]
        @rows.drop(1).each { |k, v| lines << "| #{k} | `#{v}` |" }
        lines.join("\n") + "\n"
      end
    end
  end
end
