# frozen_string_literal: true

require_relative "lib/skeleton_app_vision/version"

Gem::Specification.new do |spec|
  spec.name = "skeleton_app_vision"
  spec.version = SkeletonAppVision::VERSION
  spec.authors = ["Jhonathas Matos"]
  spec.summary = "Sends skeleton-app-vision the inventory of a Ruby application."
  spec.description = "Gems, Ruby, OpenSSL and Linux packages, so skeleton-app-vision can tell what is vulnerable."
  spec.homepage = "https://github.com/skeleton-elixir/skeleton_app_vision"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 2.7"
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["rubygems_mfa_required"] = "true"
  spec.files = Dir["lib/**/*.rb", "exe/*", "README*.md", "LICENSE"]
  spec.bindir = "exe"
  spec.executables = ["skeleton-app-vision"]
end
