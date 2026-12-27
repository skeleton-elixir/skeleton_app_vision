defmodule Skeleton.AppVision.OsPackagesTest do
  use ExUnit.Case, async: true

  alias Skeleton.AppVision.Collector

  @moduletag :tmp_dir

  test "dpkg: usa o pacote-fonte e ignora o que foi removido", %{tmp_dir: dir} do
    path = Path.join(dir, "status")

    File.write!(path, """
    Package: libssl3
    Status: install ok installed
    Source: openssl
    Version: 3.0.11-1~deb12u2

    Package: openssl
    Status: install ok installed
    Version: 3.0.11-1~deb12u2
    Description: ferramenta
     com: dois pontos

    Package: libfoo1
    Status: install ok installed
    Source: foo (2.0-1)
    Version: 2.0-1+b1

    Package: velho
    Status: deinstall ok config-files
    Version: 1.0
    """)

    assert [
             %{"name" => "foo", "version" => "2.0-1"},
             %{"name" => "openssl", "ecosystem" => "deb"}
           ] =
             Collector.os_packages(path, "/nada")
  end

  test "apk: usa a origem", %{tmp_dir: dir} do
    path = Path.join(dir, "installed")
    File.write!(path, "C:x\nP:libcrypto3\nV:3.1.4-r0\no:openssl\n\nP:musl\nV:1.2.4-r2\n")

    assert [
             %{"name" => "musl"},
             %{"name" => "openssl", "version" => "3.1.4-r0", "ecosystem" => "apk"}
           ] =
             Collector.os_packages("/nada", path)
  end

  test "fora do Linux não envia nada" do
    assert Collector.os_packages("/nada", "/nada") == []
  end
end
