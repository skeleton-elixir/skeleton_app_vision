defmodule AppWeb.PanelSession do
  @moduledoc """
  Login session of the panel. There is a single login, taken from
  `config :app, :panel_auth, username: ..., password: ...` (`PANEL_USER` and `PANEL_PASSWORD`).
  Without that config the panel is open, which is the default in dev and test.

  The signed session cookie keeps an HMAC of the credentials, so changing the password
  signs everybody out. The login expires after 7 days.
  """

  @key "panel_auth"
  @max_age 7 * 24 * 60 * 60

  def enabled?, do: credentials() != nil

  def valid_credentials?(username, password) when is_binary(username) and is_binary(password) do
    case credentials() do
      nil ->
        false

      credentials ->
        user_ok? = Plug.Crypto.secure_compare(username, credentials[:username])
        password_ok? = Plug.Crypto.secure_compare(password, credentials[:password])
        user_ok? and password_ok?
    end
  end

  def valid_credentials?(_username, _password), do: false

  @doc "Whether the session (string keys) may see the panel."
  def signed_in?(session) do
    case {credentials(), session[@key]} do
      {nil, _} ->
        true

      {credentials, %{"mac" => mac, "at" => at}} ->
        Plug.Crypto.secure_compare(mac, mac(credentials)) and now() - at < @max_age

      _ ->
        false
    end
  end

  def sign_in(conn) do
    conn
    |> Plug.Conn.configure_session(renew: true)
    |> Plug.Conn.clear_session()
    |> Plug.Conn.put_session(@key, %{"mac" => mac(credentials()), "at" => now()})
    |> Plug.Conn.put_session(:live_socket_id, "panel:#{Ecto.UUID.generate()}")
  end

  def sign_out(conn) do
    if id = Plug.Conn.get_session(conn, :live_socket_id) do
      AppWeb.Endpoint.broadcast(id, "disconnect", %{})
    end

    conn
    |> Plug.Conn.configure_session(renew: true)
    |> Plug.Conn.clear_session()
  end

  @doc "LiveView hook: live navigation and reconnects do not run the router plugs."
  def on_mount(:default, _params, session, socket) do
    if signed_in?(session),
      do: {:cont, socket},
      else: {:halt, Phoenix.LiveView.redirect(socket, to: "/login")}
  end

  defp credentials, do: Application.get_env(:app, :panel_auth)

  defp mac(credentials) do
    data = [credentials[:username], 0, credentials[:password]]

    :crypto.mac(:hmac, :sha256, AppWeb.Endpoint.config(:secret_key_base), data)
    |> Base.encode64()
  end

  defp now, do: System.system_time(:second)
end
