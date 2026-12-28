defmodule Skeleton.AppVision.OsPackagesTest do
  use ExUnit.Case, async: true

  alias Skeleton.AppVision.Collector

  @moduletag :tmp_dir

  test "dpkg: uses the source package and ignores what was removed", %{tmp_dir: dir} do
    path = Path.join(dir, "status")

    File.write!(path, """
    Package: libssl3
    Status: install ok installed
    Source: openssl
    Version: 3.0.11-1~deb12u2

    Package: openssl
    Status: install ok installed
    Version: 3.0.11-1~deb12u2
    Description: tool
     with: a colon

    Package: libfoo1
    Status: install ok installed
    Source: foo (2.0-1)
    Version: 2.0-1+b1

    Package: old
    Status: deinstall ok config-files
    Version: 1.0
    """)

    assert [
             %{"name" => "foo", "version" => "2.0-1"},
             %{"name" => "openssl", "ecosystem" => "deb"}
           ] =
             Collector.os_packages(path, "/nothing")
  end

  test "apk: uses the origin", %{tmp_dir: dir} do
    path = Path.join(dir, "installed")
    File.write!(path, "C:x\nP:libcrypto3\nV:3.1.4-r0\no:openssl\n\nP:musl\nV:1.2.4-r2\n")

    assert [
             %{"name" => "musl"},
             %{"name" => "openssl", "version" => "3.1.4-r0", "ecosystem" => "apk"}
           ] =
             Collector.os_packages("/nothing", path)
  end

  test "outside Linux nothing is sent" do
    assert Collector.os_packages("/nothing", "/nothing") == []
  end
end
