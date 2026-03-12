defmodule WordleGame.Application do
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      WordleGameWeb.Telemetry,
      {Registry, keys: :unique, name: WordleGame.GameRegistry},
      WordleGame.GameSupervisor,
      {Phoenix.PubSub, name: WordleGame.PubSub},
      WordleGameWeb.Endpoint
    ]

    opts = [strategy: :one_for_one, name: WordleGame.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @impl true
  def config_change(changed, _new, removed) do
    WordleGameWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
