defmodule WordleGameWeb.PlayerSessionPlug do
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    if get_session(conn, :player_id) do
      conn
    else
      player_id = generate_id()
      put_session(conn, :player_id, player_id)
    end
  end

  defp generate_id do
    :crypto.strong_rand_bytes(12) |> Base.url_encode64(padding: false)
  end
end
