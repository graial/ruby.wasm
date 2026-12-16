# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "ruby_wasm/release_bundle/build_summary"

RSpec.describe RubyWasm::ReleaseBundle::BuildSummary do
  def tree(root, target, build_name)
    File.join(root, "build", target, "ruby-#{build_name}", "install", "usr", "local", "lib", "ruby", "4.0.0", "wasm32-wasi")
  end

  def rbconfig(major, minor, teeny, patchlevel)
    %w[MAJOR MINOR TEENY PATCHLEVEL].zip([major, minor, teeny, patchlevel])
      .map { |k, v| %(  CONFIG["#{k}"] = "#{v}"\n) }.join
  end

  it "reads the Ruby and its patchlevel from the Build's own rbconfig.rb" do
    expect(described_class.rbconfig_rows(rbconfig("4", "0", "10", "200"))).to eq(
      [["Ruby", "4.0.10"], ["Ruby patchlevel", "200"]]
    )
  end

  it "says so when rbconfig.rb is missing or silent, instead of stopping" do
    expect(described_class.rbconfig_rows(nil)).to eq([["rbconfig.rb", "not found in the Build tree"]])
    expect(described_class.rbconfig_rows("")).to eq([["Ruby", "not stated"], ["Ruby patchlevel", "not stated"]])
  end

  it "names a tarball source as having no revision" do
    Dir.mktmpdir do |root|
      dir = File.join(root, "4.0")
      FileUtils.mkdir_p(dir)
      expect(described_class.source_revision(dir)).to eq("not a git checkout (a tarball source)")
      expect(described_class.source_revision(File.join(root, "absent"))).to start_with("no checkout at ")
    end
  end

  it "gathers a tarball Build's facts and the inputs from the environment" do
    Dir.mktmpdir do |root|
      build_name = "4.0-wasm32-unknown-wasip1-full"
      FileUtils.mkdir_p(tree(root, "wasm32-unknown-wasip1", build_name))
      File.write(File.join(tree(root, "wasm32-unknown-wasip1", build_name), "rbconfig.rb"), rbconfig("4", "0", "10", "200"))
      FileUtils.mkdir_p(File.join(root, "build", "checkouts", "4.0"))
      FileUtils.mkdir_p(File.join(root, "build", "toolchain", "wasi-sdk-24.0"))
      env = { "RUBY_WASM_ADDITIONAL_EXTS" => "bigdecimal", "RUBY_WASM_OPENSSL_VERSION" => "3.5.10" }
      summary = described_class.gather(root, build_name, "c" * 40, env)
      expect(summary.rows).to include(
        ["Ruby", "4.0.10"], ["wasi-sdk", "wasi-sdk-24.0"],
        ["RUBY_WASM_ADDITIONAL_EXTS", "bigdecimal"], ["RUBY_WASM_OPENSSL_SHA256", "unset"],
        ["Ruby source revision", "not a git checkout (a tarball source)"]
      )
      expect(summary.to_markdown).to start_with("### #{build_name}\n")
      expect(summary.to_markdown).to include("| Commit built | `#{"c" * 40}` |")
    end
  end

  it "reports a malformed Build name rather than guessing its tree" do
    summary = described_class.gather("/nowhere", "nonsense", "c" * 40, {})
    expect(summary.rows.last).to eq(["Build name", "not <version>-<triple>-<profile>"])
  end
end
