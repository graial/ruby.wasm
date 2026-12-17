# frozen_string_literal: true

require "json"

module RubyWasm
  module ReleaseBundle
    # Finds newer patch releases of what config/build-inputs.yml pins, and moves
    # a pin. Pure: text in, values out. It stays within the pinned minor
    # release: another one is a decision, not an update.
    module DependencyReleases
      VERSION = /\d+\.\d+\.\d+/

      # ls_remote: `git ls-remote --tags` of OpenSSL's repository.
      def self.openssl_versions(ls_remote)
        ls_remote.scan(%r{refs/tags/openssl-(#{VERSION})$}).flatten.uniq
      end

      # json: RubyGems' list of a gem's versions => {version => sha256}.
      def self.gem_versions(json)
        JSON.parse(json).reject { |v| v["prerelease"] || v["platform"] != "ruby" }
          .to_h { |v| [v["number"], v["sha"]] }
      end

      # The newest of versions in current's minor release, if newer than it.
      def self.newer(current, versions)
        segments = ->(v) { v.split(".").map(&:to_i) }
        newest = versions.grep(/\A#{VERSION}\z/).select { |v| segments.(v)[0, 2] == segments.(current)[0, 2] }.max_by(&segments)
        newest if newest && (segments.(newest) <=> segments.(current)) == 1
      end

      # The file's text with one pin moved. Both the old version and the old
      # digest must be there once, so a comment is never rewritten by mistake.
      def self.bump(text, from:, to:)
        old = /version: "#{Regexp.escape(from.fetch("version"))}"(\s+)sha256: "#{Regexp.escape(from.fetch("sha256"))}"/
        count = text.scan(old).length
        raise ArgumentError, "the pin of #{from["version"]} appears #{count} times, not once" unless count == 1
        raise ArgumentError, "#{to["sha256"].inspect} is not a SHA-256" unless to["sha256"].to_s.match?(/\A\h{64}\z/)
        text.sub(old) { %(version: "#{to.fetch("version")}"#{$1}sha256: "#{to.fetch("sha256")}") }
      end
    end
  end
end
