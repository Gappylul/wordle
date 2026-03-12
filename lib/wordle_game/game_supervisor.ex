defmodule WordleGame.GameSupervisor do
  use DynamicSupervisor

  def start_link(_opts) do
    DynamicSupervisor.start_link(__MODULE__, :ok, name: __MODULE__)
  end

  def init(:ok) do
    DynamicSupervisor.init(strategy: :one_for_one)
  end

  def start_room(room_code) do
    DynamicSupervisor.start_child(__MODULE__, {WordleGame.GameServer, room_code})
  end

  def generate_room_code do
    for _ <- 1..6, into: "", do: <<Enum.random(?A..?Z)>>
  end
end
