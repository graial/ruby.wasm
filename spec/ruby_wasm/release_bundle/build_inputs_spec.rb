# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "ruby_wasm/release_bundle/build_inputs"

RSpec.describe RubyWasm::ReleaseBundle::BuildInputs do
  root = File.expand_path("../../..", __dir__)
  file = File.join(root, "config/build-inputs.yml")
  let(:config) { YAML.safe_load_file(file) }
  let(:sha) { "a" * 64 }

  def vars(name, added = "") = described_class.variables(config, name, added)

  describe "config/build-inputs.yml" do
    it "gives both Rubies' full the same trimmed OpenSSL and the same openssl gem" do
      old, new = vars("3.3-a-b-c-full"), vars("4.0-a-b-c-full")
      expect(old["RUBY_WASM_OPENSSL_CONFIGURE_ARGS"]).to eq(new["RUBY_WASM_OPENSSL_CONFIGURE_ARGS"])
      gem = "openssl:#{config["gems"]["openssl"]["version"]}:#{config["gems"]["openssl"]["sha256"]}"
      expect(old["RUBY_WASM_EXT_GEMS"]).to eq(gem)
      expect(new["RUBY_WASM_EXT_GEMS"]).to eq("#{gem},bigdecimal")
    end

    it "takes ripper out of 4.0's full only, and adds bigdecimal to it" do
      expect(vars("4.0-a-full")).to include("RUBY_WASM_EXCLUDED_EXTS" => "ripper", "RUBY_WASM_ADDITIONAL_EXTS" => "bigdecimal")
      expect(vars("3.3-a-full")).to include("RUBY_WASM_EXCLUDED_EXTS" => "", "RUBY_WASM_ADDITIONAL_EXTS" => "")
    end

    it "gives 4.1's full what it gives 4.0's" do
      expect(vars("4.1-a-full")).to eq(vars("4.0-a-full"))
    end

    it "gives minimal, and a Build it doesn't list, the OpenSSL version alone" do
      %w[4.0-a-minimal 4.1-a-minimal head-a-full].each do |name|
        set = vars(name).reject { |_, v| v.empty? }.keys
        expect(set).to eq(%w[RUBY_WASM_OPENSSL_VERSION RUBY_WASM_OPENSSL_SHA256])
      end
    end

    it "keeps what applications and consumers rely on" do
      kept = %w[
        no-deprecated no-ec no-ecx no-ml-dsa no-ml-kem no-aes no-rsa no-chacha no-poly1305 no-scrypt
        no-rmd160 no-blake2 no-md5 no-ecdsa no-ecdh no-tls no-pic
      ]
      expect(config["openssl_trim"] & kept).to eq([])
      expect(config["openssl_trim"].uniq).to eq(config["openssl_trim"])
    end
  end

  it "adds a run's own extensions to the Build's, once each" do
    expect(vars("4.0-a-full", "digest,bigdecimal")["RUBY_WASM_ADDITIONAL_EXTS"]).to eq("bigdecimal,digest")
  end

  it "refuses a key nothing reads, a bad pin, a bad option and a bad name" do
    expect { described_class.variables(config.merge("oppenssl" => {}), "4.0-a-full") }.to raise_error(ArgumentError, /oppenssl/)
    typo = config.merge("builds" => { "4.0-full" => { "exclude_exts" => ["ripper"] } })
    expect { described_class.variables(typo, "4.0-a-full") }.to raise_error(ArgumentError, /exclude_exts/)
    expect { described_class.variables(config.merge("openssl" => { "version" => "3.5.10" }), "4.0-a-full") }.to raise_error(ArgumentError, /sha256/)
    expect { described_class.variables(config.merge("openssl_trim" => ["--prefix=/x"]), "4.0-a-full") }.to raise_error(ArgumentError, /no-…/)
    expect { vars("nonsense") }.to raise_error(ArgumentError, /nonsense/)
  end

  describe "bin/build-inputs check" do
    around { |example| Dir.mktmpdir { |dir| @dir = dir; example.run } }

    def check(env, reference = "none")
      unset = described_class::CHECKED.to_h { |n| [n, nil] }
      script = File.expand_path("../../../bin/build-inputs", __dir__)
      Open3.capture3(unset.merge(env), RbConfig.ruby, script, "check", @dir, reference)
    end

    def commit_reading(*names)
      FileUtils.mkdir_p(File.join(@dir, "lib/ruby_wasm/build/product"))
      File.write(File.join(@dir, "lib/ruby_wasm/cli.rb"), "")
      File.write(File.join(@dir, "lib/ruby_wasm/build/product/x.rb"), names.join(" "))
    end

    it "stops a commit that would ignore an input, and names it" do
      commit_reading("RUBY_WASM_EXT_GEMS")
      _o, err, st = check({ "RUBY_WASM_EXT_GEMS" => "openssl", "RUBY_WASM_EXCLUDED_EXTS" => "ripper" })
      expect(st.exitstatus).to eq(2)
      expect(err).to include("doesn't read RUBY_WASM_EXCLUDED_EXTS:")
    end

    it "passes a commit that reads them, and any commit when none is set" do
      commit_reading
      expect(check({}).last).to be_success
      commit_reading(*described_class::CHECKED)
      expect(check({ "RUBY_WASM_EXCLUDED_EXTS" => "ripper" }).last).to be_success
    end

    it "holds a Build to the inputs its fixture was built with, and a seed to none" do
      commit_reading(*described_class::CHECKED)
      fixture = File.join(@dir, "fixture")
      FileUtils.mkdir_p(fixture)
      env = { "RUBY_WASM_EXCLUDED_EXTS" => "ripper" }
      expect(check(env, fixture).last).to be_success
      File.write(File.join(fixture, "tree-before.sha256"), "")
      _o, err, st = check(env, fixture)
      expect(st.exitstatus).to eq(2)
      expect(err).to include("built with other inputs")
      File.write(File.join(fixture, "build-inputs"), described_class.to_text(env))
      expect(check(env, fixture).last).to be_success
      expect(check({}, fixture).last.exitstatus).to eq(2)
    end
  end
end
