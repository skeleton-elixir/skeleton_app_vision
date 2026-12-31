# frozen_string_literal: true

require "minitest/autorun"
require "socket"
require "tempfile"
require "skeleton_app_vision"

class LibTest < Minitest::Test
  LOCK = <<~LOCKFILE
    GEM
      remote: https://rubygems.org/
      specs:
        actionpack (7.1.0)
          rack (>= 2.2.4)
        rack (3.0.8)

    PLATFORMS
      ruby

    DEPENDENCIES
      actionpack

    BUNDLED WITH
       2.5.0
  LOCKFILE

  def test_direct_and_transitive_from_the_lockfile
    Tempfile.create("Gemfile.lock") do |file|
      file.write(LOCK)
      file.flush
      gems = SkeletonAppVision::Collector.gems(file.path).to_h { |c| [c["name"], c] }
      assert gems["actionpack"]["direct"]
      refute gems["rack"]["direct"]
      assert_equal ["actionpack"], gems["rack"]["via"]
      assert_equal "rubygems", gems["rack"]["ecosystem"]
    end
  end

  def test_dpkg_reports_the_source_package
    Tempfile.create("status") do |file|
      file.write("Package: libssl3\nStatus: install ok installed\nSource: openssl\nVersion: 3.0.1\n\n" \
                 "Package: gone\nStatus: deinstall ok config-files\nVersion: 1\n")
      file.flush
      found = SkeletonAppVision::Collector.os_packages(file.path, "/none")
      assert_equal [%w[openssl 3.0.1]], found.map { |c| [c["name"], c["version"]] }
    end
  end

  def test_sends_with_the_token_and_never_raises
    server = TCPServer.new("127.0.0.1", 0)
    received = Thread.new do
      socket = server.accept
      head = +""
      head << socket.gets until head.end_with?("\r\n\r\n")
      body = socket.read(head[/Content-Length: (\d+)/i, 1].to_i)
      socket.print "HTTP/1.1 201 Created\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      socket.close
      [head, JSON.parse(body)]
    end

    assert SkeletonAppVision.report(url: "http://127.0.0.1:#{server.addr[1]}", token: "avt_x")
    head, body = received.value
    assert_match %r{\APOST /api/ingest}, head
    assert_match(/Authorization: Bearer avt_x/i, head)
    assert body.key?("components")
    capture_io { refute SkeletonAppVision.report(url: "http://127.0.0.1:1", token: "avt_x", timeout: 1) }
  end
end
