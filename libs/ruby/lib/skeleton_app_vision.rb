# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

require_relative "skeleton_app_vision/version"
require_relative "skeleton_app_vision/collector"

# Sends skeleton-app-vision the inventory of a Ruby application. A failure here never breaks the application.
module SkeletonAppVision
  module_function

  def collect(environment = nil, lockfile: nil)
    Collector.collect(environment, lockfile: lockfile)
  end

  # Returns true if the server accepted the inventory. Never raises.
  def report(url: nil, token: nil, environment: nil, timeout: 10)
    url = (url || ENV["SKELETON_APP_VISION_URL"]).to_s.strip.sub(%r{/+\z}, "")
    token = (token || ENV["SKELETON_APP_VISION_TOKEN"]).to_s.strip
    if url.empty? || token.empty?
      warn "skeleton-app-vision: SKELETON_APP_VISION_URL or SKELETON_APP_VISION_TOKEN is missing"
      return false
    end

    uri = URI("#{url}/api/ingest")
    request = Net::HTTP::Post.new(uri, "Authorization" => "Bearer #{token}", "Content-Type" => "application/json")
    request.body = JSON.generate(collect(environment))
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                                  open_timeout: timeout, read_timeout: timeout) do |http|
      http.request(request)
    end
    return true if response.is_a?(Net::HTTPSuccess)

    warn "skeleton-app-vision: could not send the inventory: HTTP #{response.code}"
    false
  rescue StandardError => e
    warn "skeleton-app-vision: could not send the inventory: #{e.message}"
    false
  end

  # Call once when the application starts.
  def report_in_background(**options)
    Thread.new { report(**options) }
  end
end
