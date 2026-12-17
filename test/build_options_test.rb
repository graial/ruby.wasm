require "test-unit"
require "tmpdir"
require "fileutils"
require_relative "../lib/ruby_wasm"
require_relative "../lib/ruby_wasm/cli"

module BuildOptionsHelper
  # Runs file operations for real and records commands instead of running them.
  class Executor
    attr_reader :commands

    def initialize(&on_system)
      @commands = []
      @on_system = on_system
    end

    def system(*args, chdir: nil, env: nil)
      @commands << args
      @on_system&.call(args, chdir)
    end

    def rm_rf(path) = FileUtils.rm_rf(path)
    def rm_f(path) = FileUtils.rm_f(path)
    def mkdir_p(path) = FileUtils.mkdir_p(path)
    def cp_r(src, dest) = FileUtils.cp_r(src, dest)
    def write(path, data) = File.write(path, data)
  end

  def with_env(env)
    saved = env.keys.to_h { |k| [k, ENV[k]] }
    env.each { |k, v| ENV[k] = v }
    yield
  ensure
    saved.each { |k, v| ENV[k] = v }
  end

  def key(product)
    digest = Digest::SHA256.new
    product.cache_key(digest)
    digest.hexdigest
  end

  def write(path, data)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, data)
  end
end

class OpenSSLConfigureArgsTest < Test::Unit::TestCase
  include BuildOptionsHelper

  def product(args, dir = "/build")
    with_env("RUBY_WASM_OPENSSL_CONFIGURE_ARGS" => args, "RUBY_WASM_OPENSSL_VERSION" => nil) do
      target = RubyWasm::Target.new("wasm32-unknown-wasip1")
      toolchain = Object.new
      def toolchain.wasi_sysroot? = true
      def toolchain.method_missing(name, *) = name.to_s
      def toolchain.respond_to_missing?(*) = true
      RubyWasm::OpenSSLProduct.new(dir, target, toolchain)
    end
  end

  def test_the_options_reach_configure
    assert_equal %w[no-dsa no-rc2], product("no-dsa  no-rc2").configure_args - product(nil).configure_args
    assert_equal product(nil).configure_args, product("").configure_args
  end

  def test_the_options_change_the_cache_key_but_not_the_directory
    plain, trimmed = product(nil), product("no-dsa")
    assert_not_equal key(plain), key(trimmed)
    assert_equal plain.product_build_dir, trimmed.product_build_dir
    assert_equal Digest::SHA256.hexdigest(plain.name), key(plain)
  end

  def test_a_build_made_with_other_options_is_not_reused
    Dir.mktmpdir do |dir|
      plain, trimmed = product(nil, dir), product("no-dsa no-rc2", dir)
      assert_false plain.built?
      write(File.join(plain.install_root, "lib", "libssl.a"), "")
      assert_true plain.built?
      assert_false trimmed.built?
      write(trimmed.configure_stamp, "no-dsa no-rc2\n")
      assert_true trimmed.built?
      assert_false plain.built?
    end
  end
end

class ExcludedExtsTest < Test::Unit::TestCase
  include BuildOptionsHelper

  def default_exts(profile, env)
    unset = { "RUBY_WASM_EXCLUDED_EXTS" => nil, "RUBY_WASM_ADDITIONAL_EXTS" => nil }
    with_env(unset.merge(env)) do
      cli = RubyWasm::CLI.new(stdout: $stdout, stderr: $stderr)
      options = { ruby_version: "4.0", target_triplet: "wasm32-unknown-wasip1", profile: profile, patches: [] }
      cli.send(:build_config, options)[:default_exts].split(",")
    end
  end

  def test_full_leaves_the_named_extensions_out
    full = default_exts("full", {})
    assert_include full, "ripper"
    assert_equal full - ["ripper"], default_exts("full", "RUBY_WASM_EXCLUDED_EXTS" => "ripper")
    assert_equal full - ["ripper"] + ["bigdecimal"],
                 default_exts("full", "RUBY_WASM_EXCLUDED_EXTS" => "ripper", "RUBY_WASM_ADDITIONAL_EXTS" => "bigdecimal")
  end

  def test_empty_leaves_nothing_out
    assert_equal default_exts("full", {}), default_exts("full", "RUBY_WASM_EXCLUDED_EXTS" => "")
  end

  def test_an_extension_the_profile_does_not_build_stops_the_build
    error = assert_raise(RuntimeError) { default_exts("full", "RUBY_WASM_EXCLUDED_EXTS" => "riper") }
    assert_match(/RUBY_WASM_EXCLUDED_EXTS names riper/, error.message)
  end
end

class ExtGemTest < Test::Unit::TestCase
  include BuildOptionsHelper

  SHA = "ab" * 32

  def source(dir, gems, type: "tarball")
    with_env("RUBY_WASM_EXT_GEMS" => gems) do
      RubyWasm::BuildSource.new({ name: "4.0", type: type, url: "https://example.test/ruby.tar.gz", path: dir }, dir)
    end
  end

  # What a Ruby release unpacks to, as far as these tests need.
  def unpack_ruby(src_dir)
    write("#{src_dir}/configure", "")
    write("#{src_dir}/ext/openssl/extconf.rb", "old")
    write("#{src_dir}/ext/openssl/removed.c", "old")
    write("#{src_dir}/.bundle/gems/bigdecimal-4.0.1/ext/bigdecimal/extconf.rb", "bundled")
    write("#{src_dir}/.bundle/gems/bigdecimal-4.0.1/lib/bigdecimal.rb", "bundled")
    write("#{src_dir}/.bundle/gems/bigdecimal-4.0.1/bigdecimal-4.0.1.gemspec", "4.0.1")
    write("#{src_dir}/.bundle/gems/bigdecimal-4.0.1/bigdecimal.gemspec", "reads the version from a file")
    write("#{src_dir}/gems/bigdecimal-4.0.1.gem", "")
    write("#{src_dir}/gems/bundled_gems", "# name version url\nbigdecimal 4.0.1 https://x\nbigdecimal-more 1.0 https://y\n")
  end

  def build_gem(path)
    Dir.mktmpdir do |dir|
      write("#{dir}/ext/openssl/extconf.rb", "new")
      write("#{dir}/lib/openssl.rb", "new")
      spec = Gem::Specification.new do |s|
        s.name, s.version, s.summary, s.authors = "openssl", "4.1.0", "test", ["test"]
        s.files = %w[ext/openssl/extconf.rb lib/openssl.rb]
        s.extensions = %w[ext/openssl/extconf.rb]
      end
      Dir.chdir(dir) { Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Gem::Package.build(spec, true, false, path) } }
    end
  end

  def executor(src_dir)
    Executor.new do |args, _|
      case args
      in ["curl", *, "-o", file, String => url] if url.end_with?(".gem") then build_gem(file)
      in ["tar", *] then unpack_ruby(src_dir)
      else nil
      end
    end
  end

  def test_entries
    gems = RubyWasm::ExtGem.parse("openssl:4.1.0:#{SHA.upcase}, bigdecimal,json:2.9.1")
    assert_equal ["openssl:4.1.0:#{SHA}", "bigdecimal", "json:2.9.1"], gems.map(&:to_s)
    assert_equal "https://rubygems.org/downloads/openssl-4.1.0.gem", gems.first.url
    assert_equal [], RubyWasm::ExtGem.parse(nil)
    assert_equal [], RubyWasm::ExtGem.parse("")
  end

  def test_a_malformed_entry_stops_the_build
    ["openssl:", "openssl:4.1.0:abc", "../x:1", "a:1:#{SHA}:b", "openssl:latest"].each do |text|
      error = assert_raise(RuntimeError, text) { RubyWasm::ExtGem.parse(text) }
      assert_match(/RUBY_WASM_EXT_GEMS/, error.message)
    end
  end

  def test_gems_are_placed_in_ext
    Dir.mktmpdir do |dir|
      src = source(dir, "openssl:4.1.0,bigdecimal")
      src.build(executor(src.src_dir))
      ext = "#{src.src_dir}/ext"
      assert_equal "new", File.read("#{ext}/openssl/extconf.rb")
      assert_equal "new", File.read("#{ext}/openssl/lib/openssl.rb")
      assert_path_not_exist "#{ext}/openssl/removed.c"
      assert_equal "4.1.0", Gem::Specification.load("#{ext}/openssl/openssl.gemspec").version.to_s
      assert_equal "bundled", File.read("#{ext}/bigdecimal/extconf.rb")
      assert_equal "bundled", File.read("#{ext}/bigdecimal/lib/bigdecimal.rb")
      assert_equal "4.0.1", File.read("#{ext}/bigdecimal/bigdecimal.gemspec")
      # Nothing is left for Ruby to build and install a second time.
      assert_path_not_exist "#{src.src_dir}/.bundle/gems/bigdecimal-4.0.1"
      assert_path_not_exist "#{src.src_dir}/gems/bigdecimal-4.0.1.gem"
      assert_equal "# name version url\nbigdecimal-more 1.0 https://y\n", File.read("#{src.src_dir}/gems/bundled_gems")
    end
  end

  def test_a_source_holding_the_same_gems_is_reused_and_another_is_fetched_again
    Dir.mktmpdir do |dir|
      build = lambda do |gems|
        src = source(dir, gems)
        run = executor(src.src_dir)
        src.build(run)
        run.commands.map(&:first)
      end
      assert_equal %w[curl tar curl], build.call("openssl:4.1.0")
      assert_equal [], build.call("openssl:4.1.0")
      assert_equal %w[curl tar], build.call("bigdecimal")
      assert_equal "old", File.read("#{dir}/checkouts/4.0/ext/openssl/extconf.rb")
      assert_equal %w[curl tar], build.call(nil)
      assert_equal [], build.call(nil)
    end
  end

  def test_the_checksum_is_held
    Dir.mktmpdir do |dir|
      src = source(dir, "openssl:4.1.0:#{SHA}")
      error = assert_raise(RuntimeError) { src.build(executor(src.src_dir)) }
      assert_match(/openssl-4\.1\.0\.gem: sha256 is/, error.message)
      assert_false src.ext_gems_placed?
    end
  end

  def test_a_gem_this_ruby_does_not_bundle_stops_the_build
    Dir.mktmpdir do |dir|
      src = source(dir, "nokogiri")
      error = assert_raise(RuntimeError) { src.build(executor(src.src_dir)) }
      assert_match(/bundles no nokogiri/, error.message)
    end
  end

  def test_a_local_source_is_never_changed
    Dir.mktmpdir do |dir|
      unpack_ruby("#{dir}/checkouts/4.0")
      src = source(dir, "openssl:4.1.0", type: "local")
      assert_raise(RuntimeError) { src.build(Executor.new) }
      assert_equal "old", File.read("#{dir}/checkouts/4.0/ext/openssl/extconf.rb")
    end
  end

  def test_the_gems_change_the_cache_key
    assert_not_equal key(source("/b", nil)), key(source("/b", "bigdecimal"))
    assert_equal key(source("/b", nil)), key(source("/b", ""))
  end
end
