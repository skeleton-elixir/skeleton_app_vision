# frozen_string_literal: true

require "bundler"
require "openssl"
require "time"

module SkeletonAppVision
  # Builds the inventory from Gemfile.lock and the operating system. Only names and versions.
  module Collector
    SELF = "skeleton_app_vision"
    MAX_VIA = 20 # server limit
    SHA_VARS = %w[SKELETON_APP_VISION_GIT_SHA GIT_SHA SOURCE_COMMIT GITHUB_SHA COMMIT_SHA].freeze

    module_function

    def collect(environment = nil, lockfile: nil)
      inventory = {
        "environment" => environment || present(ENV["SKELETON_APP_VISION_ENV"]) ||
                         present(ENV["RAILS_ENV"]) || present(ENV["RACK_ENV"]) || "production",
        "started_at" => Time.now.utc.iso8601,
        "lib" => { "name" => "skeleton_app_vision (ruby)", "version" => VERSION },
        "os" => os_info,
        "runtime" => [{ "name" => "Ruby", "version" => RUBY_VERSION }],
        "components" => gems(lockfile || default_lockfile) + system_components + os_packages
      }
      sha = SHA_VARS.filter_map { |name| present(ENV[name]) }.first
      inventory["git_sha"] = sha if sha
      inventory
    end

    def default_lockfile
      path = "#{ENV["BUNDLE_GEMFILE"] || File.join(Dir.pwd, "Gemfile")}.lock"
      File.exist?(path) ? path : nil
    end

    # With a Gemfile.lock: what the application declares, direct and transitive. Without it: what is loaded.
    def gems(lockfile)
      if lockfile
        parsed = Bundler::LockfileParser.new(File.read(lockfile))
        specs = parsed.specs.to_h { |s| [s.name, [s.version.to_s, s.dependencies.map(&:name)]] }
        direct = parsed.dependencies.keys
      else
        specs = Gem.loaded_specs.values.to_h do |s|
          [s.name, [s.version.to_s, s.runtime_dependencies.map(&:name)]]
        end
        direct = specs.keys - specs.values.flat_map { |_, deps| deps }
      end
      components(specs, direct)
    end

    def components(specs, direct)
      paths = direct.select { |name| specs.key?(name) }.to_h { |name| [name, []] }
      frontier = paths.keys
      until frontier.empty?
        frontier = frontier.flat_map do |parent|
          specs[parent][1].filter_map do |child|
            next if !specs.key?(child) || paths.key?(child)

            paths[child] = paths[parent] + [parent]
            child
          end
        end
      end

      specs.reject { |name, _| name == SELF }.sort.map do |name, (version, _)|
        { "ecosystem" => "rubygems", "name" => name, "version" => version,
          "direct" => direct.include?(name), "via" => (paths[name] || []).first(MAX_VIA),
          "loaded" => Gem.loaded_specs.key?(name) }
      end
    end

    def system_components
      version = OpenSSL::OPENSSL_LIBRARY_VERSION[/\d+\.\d+\.\d+/]
      version ? [package("system", "openssl", version)] : []
    end

    # Reads the package manager database (runs nothing). Outside Linux, an empty list.
    def os_packages(dpkg = "/var/lib/dpkg/status", apk = "/lib/apk/db/installed")
      if File.exist?(dpkg)
        read_packages(dpkg, "deb") { |fields| dpkg_package(fields) }
      elsif File.exist?(apk)
        read_packages(apk, "apk") { |f| f["P"] && f["V"] && [f["o"] || f["P"], f["V"]] }
      else
        []
      end
    end

    def read_packages(path, ecosystem)
      content = File.read(path, encoding: "UTF-8").scrub
      found = content.split("\n\n").filter_map do |block|
        fields = block.each_line.filter_map do |line|
          key, value = line.split(":", 2)
          [key, value.strip] if value
        end.to_h
        yield(fields)
      end
      found.uniq.sort.map { |name, version| package(ecosystem, name, version) }
    rescue SystemCallError
      []
    end

    # Advisories are per source package: "Source: openssl (3.0.11-1)".
    def dpkg_package(fields)
      return unless fields["Package"] && fields["Version"] && fields["Status"]&.end_with?(" installed")

      source = (fields["Source"] || fields["Package"]).match(/\A(\S+)(?:\s+\((.+)\))?\z/)
      source ? [source[1], source[2] || fields["Version"]] : [fields["Package"], fields["Version"]]
    end

    def package(ecosystem, name, version)
      { "ecosystem" => ecosystem, "name" => name, "version" => version, "direct" => false, "via" => [] }
    end

    def os_info(path = "/etc/os-release")
      fields = {}
      if File.exist?(path)
        File.foreach(path) do |line|
          key, value = line.strip.split("=", 2)
          fields[key] = value.delete_prefix('"').delete_suffix('"') if value
        end
      end
      require "etc"
      uname = Etc.uname
      {
        "name" => fields["PRETTY_NAME"] || (uname[:sysname] == "Darwin" ? "macOS" : uname[:sysname]),
        "release" => fields["VERSION_CODENAME"] || fields["VERSION_ID"],
        "kernel" => uname[:release],
        "id" => fields["ID"],
        "version_id" => fields["VERSION_ID"]
      }
    end

    def present(value)
      value = value.to_s.strip
      value.empty? ? nil : value
    end
  end
end
