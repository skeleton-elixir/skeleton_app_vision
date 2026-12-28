defmodule App.RateLimiterTest do
  use ExUnit.Case, async: true

  alias App.RateLimiter

  test "counts per key and blocks above the limit, telling when to retry" do
    key = {:test, System.unique_integer()}

    assert {:ok, 1} = RateLimiter.hit(key, 2, 60)
    assert {:ok, 0} = RateLimiter.hit(key, 2, 60)
    assert {:error, retry} = RateLimiter.hit(key, 2, 60)
    assert retry in 1..60
  end

  test "different keys are not mixed" do
    a = {:test, System.unique_integer()}
    b = {:test, System.unique_integer()}

    assert {:ok, 0} = RateLimiter.hit(a, 1, 60)
    assert {:error, _} = RateLimiter.hit(a, 1, 60)
    assert {:ok, 0} = RateLimiter.hit(b, 1, 60)
  end
end
