defmodule WordleGameWeb.HomeLive do
  use WordleGameWeb, :live_view
  alias WordleGame.{GameServer, GameSupervisor}

  def mount(_params, session, socket) do
    {:ok,
     socket
     |> assign(:player_id, session["player_id"])
     |> assign(:view, :home)
     |> assign(:player_name, "")
     |> assign(:room_code_input, "")
     |> assign(:error, nil)}
  end

  def handle_params(%{"error" => "not_found"}, _uri, socket) do
    {:noreply, assign(socket, error: "Room not found. Check the code and try again.")}
  end

  def handle_params(%{"error" => "game_in_progress"}, _uri, socket) do
    {:noreply, assign(socket, error: "That game is already in progress.")}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  def handle_event("show_create", _, socket) do
    {:noreply, assign(socket, view: :create, error: nil)}
  end

  def handle_event("show_join", _, socket) do
    {:noreply, assign(socket, view: :join, error: nil)}
  end

  def handle_event("back", _, socket) do
    {:noreply, assign(socket, view: :home, error: nil)}
  end

  def handle_event("update_name", %{"value" => name}, socket) do
    {:noreply, assign(socket, player_name: name)}
  end

  def handle_event("update_code", %{"value" => code}, socket) do
    {:noreply, assign(socket, room_code_input: String.upcase(code))}
  end

  def handle_event("create_room", _params, socket) do
    name = String.trim(socket.assigns.player_name)

    if name == "" do
      {:noreply, assign(socket, error: "Please enter your name.")}
    else
      room_code = GameSupervisor.generate_room_code()

      case GameSupervisor.start_room(room_code) do
        {:ok, _} ->
          GameServer.join(room_code, socket.assigns.player_id, name)
          {:noreply, push_navigate(socket, to: ~p"/room/#{room_code}?name=#{name}")}

        {:error, _} ->
          {:noreply, assign(socket, error: "Could not create room. Try again.")}
      end
    end
  end

  def handle_event("join_room", _params, socket) do
    name = String.trim(socket.assigns.player_name)
    code = String.trim(socket.assigns.room_code_input)

    cond do
      name == "" ->
        {:noreply, assign(socket, error: "Please enter your name.")}

      String.length(code) != 6 ->
        {:noreply, assign(socket, error: "Room code must be 6 characters.")}

      not GameServer.room_exists?(code) ->
        {:noreply, assign(socket, error: "Room not found. Check the code.")}

      true ->
        {:noreply, push_navigate(socket, to: ~p"/room/#{code}?name=#{name}")}
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="home-page">
        <div class="home-inner">
          <div class="home-logo">
            <div class="logo-tiles">
              <span class="logo-tile green">W</span>
              <span class="logo-tile yellow">O</span>
              <span class="logo-tile green">R</span>
              <span class="logo-tile gray">D</span>
              <span class="logo-tile yellow">L</span>
              <span class="logo-tile green">E</span>
            </div>
            <p class="logo-sub">BATTLES</p>
          </div>

          <%= if @error do %>
            <div class="error-banner">{@error}</div>
          <% end %>

          <%= cond do %>
            <% @view == :home -> %>
              <div class="home-buttons">
                <button phx-click="show_create" class="btn-primary">
                  Create Room
                </button>
                <button phx-click="show_join" class="btn-secondary">
                  Join Room
                </button>
              </div>

            <% @view == :create -> %>
              <div class="form-card">
                <h2 class="form-title">Create a Room</h2>
                <input
                  id="create-name"
                  type="text"
                  placeholder="Your name"
                  value={@player_name}
                  phx-input="update_name"
                  phx-keyup="update_name"
                  maxlength="20"
                  class="text-input"
                  autocomplete="off"
                />
                <button phx-click="create_room" class="btn-primary">
                  Create & Enter Lobby
                </button>
                <button phx-click="back" class="btn-ghost">Back</button>
              </div>

            <% @view == :join -> %>
              <div class="form-card">
                <h2 class="form-title">Join a Room</h2>
                <input
                  id="join-name"
                  type="text"
                  placeholder="Your name"
                  value={@player_name}
                  phx-input="update_name"
                  phx-keyup="update_name"
                  maxlength="20"
                  class="text-input"
                  autocomplete="off"
                />
                <input
                  id="join-code"
                  type="text"
                  placeholder="ROOM CODE"
                  value={@room_code_input}
                  phx-input="update_code"
                  phx-keyup="update_code"
                  maxlength="6"
                  class="text-input code-input"
                  autocomplete="off"
                />
                <button phx-click="join_room" class="btn-primary">
                  Join Room
                </button>
                <button phx-click="back" class="btn-ghost">Back</button>
              </div>
          <% end %>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
