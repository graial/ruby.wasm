# frozen_string_literal: true

require "yaml"

module RubyWasm
  module ReleaseBundle
    # The environment a Build is given, from config/build-inputs.yml. Pure: a
    # parsed file in, variables out. Anything it doesn't understand stops it,
    # because an input that is ignored builds something else in silence.
    module BuildInputs
      NAME = /\A(?<version>[^-]+)-(?<target>.+)-(?<profile>[^-]+)\z/
      VERSION = /\A\d+\.\d+\.\d+\z/
      DIGEST = /\A\h{64}\z/
      KEYS = %w[openssl gems openssl_trim builds].freeze
      BUILD_KEYS = %w[openssl_trim ext_gems additional_exts excluded_exts].freeze

      # Inputs the built commit must read. A commit that predates one ignores it.
      CHECKED = %w[RUBY_WASM_OPENSSL_CONFIGURE_ARGS RUBY_WASM_EXT_GEMS RUBY_WASM_EXCLUDED_EXTS].freeze
      VARIABLES = (%w[RUBY_WASM_OPENSSL_VERSION RUBY_WASM_OPENSSL_SHA256 RUBY_WASM_ADDITIONAL_EXTS] + CHECKED).freeze

      # added: the run's own additional_exts, comma-separated or empty.
      def self.variables(config, build_name, added = "")
        match = NAME.match(build_name) or raise ArgumentError, "#{build_name.inspect} is not <version>-<triple>-<profile>"
        known(config, KEYS, "the file")
        openssl = pinned(config["openssl"], "openssl")
        key = "#{match[:version]}-#{match[:profile]}"
        build = config.fetch("builds")[key] || {} #: Hash[String, untyped]
        known(build, BUILD_KEYS, key)
        # @type var trim: Array[String]
        trim = Array(build["openssl_trim"] ? config.fetch("openssl_trim") : nil)
        bad = trim.reject { |o| o.to_s.match?(/\Ano-[a-z0-9-]+\z/) }
        raise ArgumentError, "openssl_trim holds #{bad.join(", ")}, not a no-… option" unless bad.empty?
        gems = Array(build["ext_gems"]).map { |name| ext_gem(config.fetch("gems"), name) }
        exts = (Array(build["additional_exts"]) + added.split(",")).uniq
        {
          "RUBY_WASM_OPENSSL_VERSION" => openssl["version"],
          "RUBY_WASM_OPENSSL_SHA256" => openssl["sha256"],
          "RUBY_WASM_ADDITIONAL_EXTS" => exts.join(","),
          "RUBY_WASM_OPENSSL_CONFIGURE_ARGS" => trim.join(" "),
          "RUBY_WASM_EXT_GEMS" => gems.join(","),
          "RUBY_WASM_EXCLUDED_EXTS" => Array(build["excluded_exts"]).join(",")
        }
      end

      # A gem with a pin is that release; one without is Ruby's bundled copy.
      def self.ext_gem(gems, name)
        return name unless gems.key?(name)
        pin = pinned(gems[name], "gems: #{name}")
        [name, pin["version"], pin["sha256"]].join(":")
      end

      def self.pinned(pin, where)
        ok = pin.is_a?(Hash) && pin["version"].to_s.match?(VERSION) && pin["sha256"].to_s.match?(DIGEST)
        raise ArgumentError, "#{where} needs a version and a sha256" unless ok
        pin
      end

      def self.known(hash, keys, where)
        unknown = hash.keys - keys
        raise ArgumentError, "#{where} has #{unknown.join(", ")}, which nothing reads" unless unknown.empty?
      end

      # The checked inputs that are set and that no source file mentions.
      def self.unread(env, sources)
        CHECKED.reject { |name| env[name].to_s.empty? || sources.any? { |text| text.include?(name) } }
      end

      # The form a fixture keeps them in: what is set, one per line.
      def self.to_text(env)
        CHECKED.reject { |name| env[name].to_s.empty? }.map { |name| "#{name}=#{env[name]}\n" }.join
      end
    end
  end
end
