# frozen_string_literal: true

module RubyWasm
  module ReleaseBundle
    # Compares the tarball sources a checkout builds with Ruby's own release
    # index, https://cache.ruby-lang.org/pub/ruby/index.txt, and rewrites a
    # source to a newer patch release. Pure: text in, values out.
    module RubyReleases
      Release = Struct.new(:version, :url, :sha256) do
        def minor = version.split(".")[0, 2].join(".")
        def segments = version.split(".").map(&:to_i)
      end
      Source = Struct.new(:minor, :url, :sha256) do
        def version = url[/ruby-(\d+\.\d+\.\d+)\.tar\.gz\z/, 1]
      end
      PatchRelease = Struct.new(:minor, :from, :to, :url, :sha256)
      MinorRelease = Struct.new(:version)

      FINAL = /\Aruby-(\d+\.\d+\.\d+)\z/
      SOURCE = /name:\s*"(\d+\.\d+)",\s*src:\s*\{\s*type:\s*"tarball",\s*url:\s*"([^"]+)"(?:,\s*sha256:\s*"(\h{64})")?/m

      # Final releases only: no previews, release candidates or snapshots.
      def self.parse_index(text)
        text.each_line.drop(1).filter_map do |line|
          name, url, _sha1, sha256 = line.chomp.split("\t")
          version = FINAL.match(name.to_s)&.[](1)
          next unless version && url.to_s.end_with?(".tar.gz") && sha256.to_s.match?(/\A\h{64}\z/)
          Release.new(version, url, sha256)
        end
      end

      def self.parse_sources(cli_text)
        cli_text.scan(SOURCE).map { |minor, url, sha256| Source.new(minor, url, sha256) }
      end

      # A newer patch release of each watched source, and any final x.y.0 of a
      # minor release newer than every source.
      def self.findings(sources, releases, watched)
        patch = watched.filter_map do |minor|
          source = sources.find { |s| s.minor == minor }
          raise ArgumentError, "no tarball source named #{minor}" unless source
          newest = releases.select { |r| r.minor == minor }.max_by(&:segments)
          next unless newest && source.version &&
            (newest.segments <=> source.version.split(".").map(&:to_i)) == 1
          PatchRelease.new(minor, source.version, newest.version, newest.url, newest.sha256)
        end
        top = sources.map { |s| s.minor.split(".").map(&:to_i) }.max || [0, 0]
        minors = releases.select { |r| r.segments[2].zero? && (r.segments[0, 2] <=> top) == 1 }
          .map { |r| MinorRelease.new(r.version) }.sort_by { |m| m.version.split(".").map(&:to_i) }
        [patch, minors]
      end

      # The checkout's text with one source moved to a patch release.
      def self.bump(cli_text, finding)
        source = parse_sources(cli_text).find { |s| s.minor == finding.minor }
        raise ArgumentError, "no tarball source named #{finding.minor}" unless source
        text = replace_once(cli_text, %("#{source.url}"), %("#{finding.url}"))
        if source.sha256
          replace_once(text, %("#{source.sha256}"), %("#{finding.sha256}"))
        else
          replace_once(text, %("#{finding.url}"), %("#{finding.url}",\n            sha256:\n              "#{finding.sha256}"))
        end
      end

      def self.replace_once(text, old, new)
        count = text.scan(old).length
        raise ArgumentError, "#{old} appears #{count} times, not once" unless count == 1
        text.sub(old) { new }
      end
    end
  end
end
