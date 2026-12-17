require "digest"
require "rubygems/package"

module RubyWasm
  # A gem with a C extension whose source is placed in a Ruby source's ext/, so
  # that Ruby's own build compiles it, links it and installs its Ruby files as
  # it does for a default gem.
  class ExtGem
    # Where a Ruby release tarball unpacks its bundled gems.
    BUNDLED = ".bundle"

    attr_reader :name, :version, :sha256

    # text: comma-separated `name`, `name:version` or `name:version:sha256`.
    def self.parse(text)
      (text || "").split(",").map(&:strip).reject(&:empty?).map do |entry|
        name, version, sha256, *rest = entry.split(":", -1)
        valid =
          rest.empty? && name.to_s.match?(/\A[A-Za-z0-9_-]+\z/) &&
            (version.nil? || version.match?(/\A\d+(\.[0-9A-Za-z]+)*\z/)) &&
            (sha256.nil? || sha256.match?(/\A\h{64}\z/))
        unless valid
          raise "RUBY_WASM_EXT_GEMS: #{entry.inspect} is not name, name:version or name:version:sha256"
        end
        new(name.to_s, version, sha256&.downcase)
      end
    end

    def initialize(name, version, sha256)
      @name, @version, @sha256 = name, version, sha256
    end

    def to_s
      [name, version, sha256].compact.join(":")
    end

    def url
      "https://rubygems.org/downloads/#{name}-#{version}.gem"
    end

    def place(executor, src_dir)
      version ? place_published(executor, src_dir) : place_bundled(executor, src_dir)
    end

    def place_published(executor, src_dir)
      file = File.join(File.dirname(src_dir), "#{name}-#{version}.gem")
      unpacked = File.join(File.dirname(src_dir), "#{name}-#{version}")
      executor.system "curl", "-fL", "-o", file, url
      BuildSource.verify_sha256(file, sha256)
      __skip__ = package = Gem::Package.new(file)
      executor.rm_rf unpacked
      executor.mkdir_p unpacked
      package.extract_files(unpacked)
      dest = copy_into_ext(executor, src_dir, unpacked)
      # Installed as the default gem's specification, which states the version.
      executor.write File.join(dest, "#{name}.gemspec"), package.spec.to_ruby
      executor.rm_rf unpacked
    end

    # Moved rather than copied. Ruby would otherwise unpack the gem again, build
    # it as a shared library too and install both, and RubyGems would then pick
    # the copy whose shared library a static build can't load.
    def place_bundled(executor, src_dir)
      pattern = File.join(src_dir, BUNDLED, "gems", "#{name}-*")
      found = Dir.glob(pattern).select { |d| File.basename(d).match?(/\A#{Regexp.escape(name)}-\d[^-]*\z/) }
      raise "RUBY_WASM_EXT_GEMS: this Ruby bundles no #{name}: name a version" unless found.size == 1
      gem_dir = found.first
      full_name = File.basename(gem_dir)
      # RubyGems' own, with the version written out. The gem's source may hold
      # another that works the version out from files it expects beside it.
      specifications = [
        File.join(gem_dir, "#{full_name}.gemspec"),
        File.join(src_dir, BUNDLED, "specifications", "#{full_name}.gemspec")
      ]
      specification = specifications.find { |path| File.file?(path) }
      raise "RUBY_WASM_EXT_GEMS: #{full_name} has no gemspec in #{src_dir}" unless specification
      dest = copy_into_ext(executor, src_dir, gem_dir)
      executor.write File.join(dest, "#{name}.gemspec"), File.read(specification)
      specifications.each { |path| executor.rm_f path }
      executor.rm_rf gem_dir
      executor.rm_f File.join(src_dir, "gems", "#{full_name}.gem")
      list = File.join(src_dir, "gems", "bundled_gems")
      executor.write list, File.readlines(list).reject { |line| line.split.first == name }.join
    end

    # ext/<name>/ holds the extension's source, with the gem's lib/ inside it,
    # which is how Ruby keeps its default gems.
    def copy_into_ext(executor, src_dir, gem_dir)
      source = File.join(gem_dir, "ext", name)
      unless File.file?(File.join(source, "extconf.rb"))
        raise "RUBY_WASM_EXT_GEMS: #{name} has no ext/#{name}/extconf.rb"
      end
      dest = File.join(src_dir, "ext", name)
      executor.rm_rf dest
      executor.cp_r source, dest
      lib = File.join(gem_dir, "lib")
      executor.cp_r lib, File.join(dest, "lib") if File.directory?(lib)
      dest
    end
  end
end
