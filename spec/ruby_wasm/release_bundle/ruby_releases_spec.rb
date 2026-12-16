# frozen_string_literal: true

require "ruby_wasm/release_bundle/ruby_releases"

RSpec.describe RubyWasm::ReleaseBundle::RubyReleases do
  sha = ->(c) { c * 64 }
  index = <<~TSV
    name\turl\tsha1\tsha256\tsha512
    ruby-3.3.3\thttps://cache.ruby-lang.org/pub/ruby/3.3/ruby-3.3.3.tar.gz\tx\t#{"1" * 64}\ty
    ruby-3.3.14\thttps://cache.ruby-lang.org/pub/ruby/3.3/ruby-3.3.14.tar.gz\tx\t#{"2" * 64}\ty
    ruby-3.3.14\thttps://cache.ruby-lang.org/pub/ruby/3.3/ruby-3.3.14.tar.xz\tx\t#{"3" * 64}\ty
    ruby-4.0.10\thttps://cache.ruby-lang.org/pub/ruby/4.0/ruby-4.0.10.tar.gz\tx\t#{"4" * 64}\ty
    ruby-4.1.0-preview2\thttps://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.0-preview2.tar.gz\tx\t#{"5" * 64}\ty
  TSV
  cli = <<~RUBY
    {
      name: "4.0",
      src: {
        type: "tarball",
        url: "https://cache.ruby-lang.org/pub/ruby/4.0/ruby-4.0.10.tar.gz",
        sha256:
          "#{"4" * 64}"
      },
    },
    {
      name: "3.3",
      src: {
        type: "tarball",
        url: "https://cache.ruby-lang.org/pub/ruby/3.3/ruby-3.3.3.tar.gz"
      },
    },
  RUBY

  let(:releases) { described_class.parse_index(index) }
  let(:sources) { described_class.parse_sources(cli) }

  it "reads final .tar.gz releases only" do
    expect(releases.map(&:version)).to eq(%w[3.3.3 3.3.14 4.0.10])
    expect(releases.find { |r| r.version == "3.3.14" }.sha256).to eq(sha.call("2"))
  end

  it "reads each tarball source, with or without a checksum" do
    expect(sources.map { |s| [s.minor, s.version, s.sha256] }).to eq(
      [["4.0", "4.0.10", sha.call("4")], ["3.3", "3.3.3", nil]]
    )
  end

  it "finds a newer patch release, comparing numbers rather than strings" do
    patch, minors = described_class.findings(sources, releases, %w[3.3 4.0])
    expect(patch.map(&:to_h)).to eq([{
      minor: "3.3", from: "3.3.3", to: "3.3.14",
      url: "https://cache.ruby-lang.org/pub/ruby/3.3/ruby-3.3.14.tar.gz", sha256: sha.call("2")
    }])
    expect(minors).to be_empty
  end

  it "reports a final x.y.0 newer than every source, and ignores previews" do
    later = described_class.parse_index(index + "ruby-4.1.0\thttps://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.0.tar.gz\tx\t#{"6" * 64}\ty\n")
    _, minors = described_class.findings(sources, later, %w[4.0])
    expect(minors.map(&:version)).to eq(["4.1.0"])
  end

  it "refuses to watch a source the checkout does not have" do
    expect { described_class.findings(sources, releases, %w[3.4]) }.to raise_error(ArgumentError, /no tarball source named 3.4/)
  end

  it "bumps a source with a checksum by replacing both strings" do
    finding = described_class::PatchRelease.new("4.0", "4.0.10", "4.0.11",
      "https://cache.ruby-lang.org/pub/ruby/4.0/ruby-4.0.11.tar.gz", sha.call("7"))
    out = described_class.bump(cli, finding)
    expect(described_class.parse_sources(out).first.to_h).to eq(
      minor: "4.0", url: finding.url, sha256: sha.call("7")
    )
    expect(described_class.parse_sources(out).last.version).to eq("3.3.3")
  end

  it "bumps a source with no checksum by adding one" do
    finding = described_class::PatchRelease.new("3.3", "3.3.3", "3.3.14",
      "https://cache.ruby-lang.org/pub/ruby/3.3/ruby-3.3.14.tar.gz", sha.call("2"))
    out = described_class.bump(cli, finding)
    expect(described_class.parse_sources(out).last.to_h).to eq(
      minor: "3.3", url: finding.url, sha256: sha.call("2")
    )
  end

  it "reads the alias table of the checkout it is pointed at" do
    path = File.expand_path("../../../lib/ruby_wasm/cli.rb", __dir__)
    expect(described_class.parse_sources(File.read(path)).map(&:minor)).to include("3.3", "4.0")
  end
end
