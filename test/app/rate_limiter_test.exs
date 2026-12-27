defmodule App.RateLimiterTest do
  use ExUnit.Case, async: true

  alias App.RateLimiter

  test "conta por chave e bloqueia acima do limite, informando quando tentar de novo" do
    key = {:teste, System.unique_integer()}

    assert {:ok, 1} = RateLimiter.hit(key, 2, 60)
    assert {:ok, 0} = RateLimiter.hit(key, 2, 60)
    assert {:error, retry} = RateLimiter.hit(key, 2, 60)
    assert retry in 1..60
  end

  test "chaves diferentes não se misturam" do
    a = {:teste, System.unique_integer()}
    b = {:teste, System.unique_integer()}

    assert {:ok, 0} = RateLimiter.hit(a, 1, 60)
    assert {:error, _} = RateLimiter.hit(a, 1, 60)
    assert {:ok, 0} = RateLimiter.hit(b, 1, 60)
  end
end
