# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"
require "ruby_wasm/release_bundle/dependency_releases"

RSpec.describe RubyWasm::ReleaseBundle::DependencyReleases do
  root = File.expand_path("../../..", __dir__)
  let(:text) { File.read(File.join(root, "config/build-inputs.yml")) }

  it "reads OpenSSL's final releases from its tags" do
    tags = %w[openssl-3.5.9 openssl-3.5.10 openssl-3.5.10^{} openssl-3.6.0-alpha1 openssl-4.0.1 OpenSSL_1_1_1w]
      .map { |t| "#{"0" * 40}\trefs/tags/#{t}\n" }.join
    expect(described_class.openssl_versions(tags)).to eq(%w[3.5.9 3.5.10 4.0.1])
  end

  it "reads a gem's final releases for Ruby, with their digests" do
    json = JSON.generate([
      { number: "4.1.1", platform: "java", prerelease: false, sha: "j" },
      { number: "4.1.1", platform: "ruby", prerelease: false, sha: "r" },
      { number: "4.2.0.pre1", platform: "ruby", prerelease: true, sha: "p" }
    ])
    expect(described_class.gem_versions(json)).to eq("4.1.1" => "r")
  end

  it "compares versions as numbers, within the minor release" do
    expect(described_class.newer("3.5.9", %w[3.5.8 3.5.9 3.5.10 3.6.1 4.0.1])).to eq("3.5.10")
    expect(described_class.newer("3.5.10", %w[3.5.9 3.5.10 4.0.1])).to be_nil
    expect(described_class.newer("3.5.10", [])).to be_nil
  end

  it "moves one pin of the real file and nothing else" do
    inputs = YAML.safe_load(text)
    gem = inputs["gems"]["openssl"]
    moved = described_class.bump(text, from: gem, to: { "version" => "9.9.9", "sha256" => "f" * 64 })
    want = YAML.safe_load(text)
    want["gems"]["openssl"] = { "version" => "9.9.9", "sha256" => "f" * 64 }
    expect(YAML.safe_load(moved)).to eq(want)
    expect(moved.lines.zip(text.lines).count { |a, b| a != b }).to eq(2)
  end

  it "refuses a pin that isn't there and a digest that isn't one" do
    expect { described_class.bump(text, from: { "version" => "0.0.1", "sha256" => "x" }, to: {}) }.to raise_error(ArgumentError, /appears 0 times/)
    gem = YAML.safe_load(text)["gems"]["openssl"]
    expect { described_class.bump(text, from: gem, to: { "version" => "4.1.1", "sha256" => "" }) }.to raise_error(ArgumentError, /not a SHA-256/)
  end

  it "does both through its command, and prints nothing when there is nothing new" do
    Dir.mktmpdir do |dir|
      config = File.join(dir, "build-inputs.yml")
      File.write(config, text)
      tags = File.join(dir, "tags")
      run = ->(*args) { Open3.capture3(RbConfig.ruby, File.join(root, "bin/check-dependency-releases"), *args) }
      from = YAML.safe_load(text)["openssl"]["version"]
      to = from.sub(/\d+\z/) { |n| (n.to_i + 1).to_s }
      File.write(tags, "0\trefs/tags/openssl-#{from}\n")
      expect(run.call("openssl", config, tags).first).to eq("")
      File.write(tags, "0\trefs/tags/openssl-#{to}\n", mode: "a")
      expect(run.call("openssl", config, tags).first).to eq("#{from} #{to} -\n")
      expect(run.call("bump", config, "openssl", to, "e" * 64).last).to be_success
      expect(YAML.safe_load_file(config)["openssl"]).to eq("version" => to, "sha256" => "e" * 64)
      expect(run.call("bump", config, "gem:absent", "1.0.0", "e" * 64).last.exitstatus).to eq(2)
    end
  end

  describe "the listener" do
    path = File.join(root, ".github/workflows/watch-dependency-releases.yml")
    listener = File.read(path)
    workflow = YAML.safe_load_file(path, aliases: true)
    job = workflow.fetch("jobs").fetch("watch")

    it "grants nothing at the top and only what proposing needs to its one job" do
      expect(workflow["permissions"]).to eq({})
      expect(job["permissions"]).to eq("contents" => "write", "pull-requests" => "write", "actions" => "write")
    end

    it "only ever starts Rehearsals, from its own branch's inputs" do
      expect(listener).not_to match(/publish=|-f publish|secrets\./)
      expect(listener).to include("-f reference=none", '--ref "$branch"')
    end

    it "watches every pinned gem, and rehearses every Build that takes one" do
      inputs = YAML.safe_load_file(File.join(root, "config/build-inputs.yml"))
      expect(job["env"]["GEMS"].split).to eq(inputs["gems"].keys)
      expect(job["env"]["REHEARSED"].split).to eq(inputs["builds"].keys)
    end

    it "reads the same branch as the Ruby listener" do
      ruby = YAML.safe_load_file(File.join(root, ".github/workflows/watch-ruby-releases.yml"), aliases: true)
      expect(job["env"]["SOURCE_BRANCH"]).to eq(ruby["jobs"]["watch"]["env"]["SOURCE_BRANCH"])
    end

    it "names no particular platform's target" do
      expect(listener).not_to match(/icp|canister|internet computer/i)
    end
  end
end
