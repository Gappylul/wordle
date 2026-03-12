defmodule WordleGameWeb.RoomLive do
  use WordleGameWeb, :live_view
  alias WordleGame.GameServer

  @round_duration_sec GameServer.round_duration_sec()

  # ── Mount & Params ──────────────────────────────────────────────────────────

  def mount(%{"code" => room_code} = params, session, socket) do
    player_id = session["player_id"]
    player_name = Map.get(params, "name", "Player")

    socket =
      socket
      |> assign(:player_id, player_id)
      |> assign(:player_name, player_name)
      |> assign(:room_code, room_code)
      |> assign_defaults()

    socket =
      if connected?(socket) do
        cond do
          is_nil(player_id) ->
            push_navigate(socket, to: ~p"/")

          not GameServer.room_exists?(room_code) ->
            push_navigate(socket, to: ~p"/?error=not_found")

          true ->
            Phoenix.PubSub.subscribe(WordleGame.PubSub, "room:#{room_code}")

            case GameServer.join(room_code, player_id, player_name) do
              {:ok, state} ->
                socket
                |> sync_state(state)
                |> maybe_start_tick(state)

              {:error, :game_in_progress} ->
                push_navigate(socket, to: ~p"/?error=game_in_progress")

              {:error, _} ->
                push_navigate(socket, to: ~p"/")
            end
        end
      else
        socket
      end

    {:ok, socket}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  def terminate(_reason, socket) do
    GameServer.leave(socket.assigns.room_code, socket.assigns.player_id)
  end

  # ── Lobby Events ────────────────────────────────────────────────────────────

  def handle_event("toggle_ready", _, socket) do
    current_ready = get_my_ready(socket.assigns)
    new_ready = !current_ready
    GameServer.set_ready(socket.assigns.room_code, socket.assigns.player_id, new_ready)
    # Update own socket immediately — PubSub echo will arrive later and is idempotent
    players =
      Map.update!(socket.assigns.players, socket.assigns.player_id, fn p ->
        %{p | ready: new_ready}
      end)
    {:noreply, assign(socket, :players, players)}
  end

  def handle_event("set_rounds", %{"rounds" => rounds_str}, socket) do
    rounds = String.to_integer(rounds_str)
    GameServer.set_rounds(socket.assigns.room_code, rounds)
    # Update own socket immediately — PubSub echo will arrive later and is idempotent
    {:noreply, assign(socket, :rounds_total, rounds)}
  end

  def handle_event("start_game", _, socket) do
    GameServer.start_game(socket.assigns.room_code)
    {:noreply, socket}
  end

  def handle_event("play_again", _, socket) do
    GameServer.reset_to_lobby(socket.assigns.room_code)
    {:noreply, socket}
  end

  def handle_event("next_round", _, socket) do
    GameServer.next_round(socket.assigns.room_code)
    {:noreply, socket}
  end

  # ── Game Events ─────────────────────────────────────────────────────────────

  def handle_event("key_pressed", %{"key" => key}, socket) do
    if socket.assigns.room_status != :playing || socket.assigns.my_completed || socket.assigns.my_gave_up do
      {:noreply, socket}
    else
      handle_key(key, socket)
    end
  end

  def handle_event("submit_guess", _, socket) do
    do_submit_guess(socket)
  end

  defp handle_key("Enter", socket), do: do_submit_guess(socket)
  defp handle_key("↵", socket), do: do_submit_guess(socket)

  defp handle_key("Backspace", socket) do
    new_input = socket.assigns.guess_input |> String.graphemes() |> Enum.drop(-1) |> Enum.join()
    {:noreply, assign(socket, guess_input: new_input, input_error: nil)}
  end

  defp handle_key("⌫", socket) do
    new_input = socket.assigns.guess_input |> String.graphemes() |> Enum.drop(-1) |> Enum.join()
    {:noreply, assign(socket, guess_input: new_input, input_error: nil)}
  end

  defp handle_key(letter, socket) when byte_size(letter) == 1 do
    if String.match?(letter, ~r/^[a-zA-Z]$/) && String.length(socket.assigns.guess_input) < 5 do
      new_input = socket.assigns.guess_input <> String.upcase(letter)
      {:noreply, assign(socket, guess_input: new_input, input_error: nil)}
    else
      {:noreply, socket}
    end
  end

  defp handle_key(_, socket), do: {:noreply, socket}

  defp do_submit_guess(socket) do
    guess = String.downcase(socket.assigns.guess_input)

    cond do
      String.length(guess) != 5 ->
        {:noreply, assign(socket, input_error: "Word must be 5 letters!")}

      true ->
        case GameServer.submit_guess(socket.assigns.room_code, socket.assigns.player_id, guess) do
          {:ok, result} ->
            new_guesses = socket.assigns.my_guesses ++ [guess]
            new_results = socket.assigns.my_results ++ [result]
            completed = guess == socket.assigns.current_word_hint || Enum.all?(result, &(&1 == :green))

            socket =
              socket
              |> assign(:my_guesses, new_guesses)
              |> assign(:my_results, new_results)
              |> assign(:my_completed, completed)
              |> assign(:my_gave_up, !completed && length(new_guesses) >= 6)
              |> assign(:guess_input, "")
              |> assign(:input_error, nil)
              |> assign(:keyboard_state, compute_keyboard_state(new_guesses, new_results))

            {:noreply, socket}

          {:error, :invalid_word} ->
            {:noreply, assign(socket, input_error: "Not in word list!")}

          {:error, :already_done} ->
            {:noreply, socket}

          {:error, _} ->
            {:noreply, assign(socket, input_error: "Something went wrong.")}
        end
    end
  end

  # ── PubSub Messages ─────────────────────────────────────────────────────────

  def handle_info({:player_joined, player, host_id}, socket) do
    players = Map.put(socket.assigns.players, player.id, player)

    {:noreply,
     socket
     |> assign(:players, players)
     |> assign(:host_id, host_id)}
  end

  def handle_info({:player_left, player_id, new_host_id}, socket) do
    players = Map.delete(socket.assigns.players, player_id)

    {:noreply,
     socket
     |> assign(:players, players)
     |> assign(:host_id, new_host_id)}
  end

  def handle_info({:player_ready_changed, player_id, ready}, socket) do
    players = put_in(socket.assigns.players, [player_id, :ready], ready)
    {:noreply, assign(socket, :players, players)}
  end

  def handle_info({:rounds_updated, rounds}, socket) do
    {:noreply, assign(socket, :rounds_total, rounds)}
  end

  def handle_info({:round_started, round_num, total_rounds, duration_sec}, socket) do
    socket =
      socket
      |> assign(:room_status, :playing)
      |> assign(:current_round, round_num)
      |> assign(:rounds_total, total_rounds)
      |> assign(:time_remaining, duration_sec)
      |> assign(:my_guesses, [])
      |> assign(:my_results, [])
      |> assign(:my_completed, false)
      |> assign(:my_gave_up, false)
      |> assign(:guess_input, "")
      |> assign(:input_error, nil)
      |> assign(:keyboard_state, %{})
      |> assign(:current_round_results, nil)
      |> assign(:round_word, nil)
      |> reset_player_round_states()
      |> start_tick()

    {:noreply, socket}
  end

  def handle_info({:player_guessed, player_id, tries, completed, gave_up}, socket) do
    players =
      update_in(socket.assigns.players, [player_id], fn p ->
        if p do
          %{p | completed: completed, gave_up: gave_up}
          |> Map.put(:tries_used, tries)
        else
          p
        end
      end)

    {:noreply, assign(socket, :players, players)}
  end

  def handle_info({:round_ended, round_result, scores}, socket) do
    socket =
      socket
      |> assign(:room_status, :round_results)
      |> assign(:scores, scores)
      |> assign(:current_round_results, round_result)
      |> assign(:round_word, round_result.word)
      |> stop_tick()

    {:noreply, socket}
  end

  def handle_info({:game_over, final_scores}, socket) do
    socket =
      socket
      |> assign(:room_status, :game_over)
      |> assign(:final_results, final_scores)
      |> stop_tick()

    {:noreply, socket}
  end

  def handle_info({:reset_to_lobby, state}, socket) do
    {:noreply,
     socket
     |> sync_state(state)
     |> assign(:my_guesses, [])
     |> assign(:my_results, [])
     |> assign(:my_completed, false)
     |> assign(:my_gave_up, false)
     |> assign(:guess_input, "")
     |> assign(:input_error, nil)
     |> assign(:keyboard_state, %{})
     |> assign(:current_round_results, nil)
     |> assign(:round_word, nil)
     |> assign(:final_results, nil)
     |> stop_tick()}
  end

  def handle_info(:tick, socket) do
    new_time = max(0, socket.assigns.time_remaining - 1)
    ref = Process.send_after(self(), :tick, 1000)
    {:noreply, assign(socket, time_remaining: new_time, tick_ref: ref)}
  end

  # ── Template ────────────────────────────────────────────────────────────────

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div
        id="room-container"
        class="room-container"
        phx-window-keydown="key_pressed"
      >
        <%!-- Header --%>
        <div class="room-header">
          <div class="room-code-badge">
            <span class="room-code-label">ROOM</span>
            <span class="room-code-value">{@room_code}</span>
          </div>
          <%= if @room_status == :playing do %>
            <div class={["timer-badge", @time_remaining <= 10 && "timer-urgent"]}>
              <.icon name="hero-clock" class="w-4 h-4" />
              <span>{@time_remaining}s</span>
            </div>
          <% end %>
          <%= if @room_status in [:playing, :round_results, :game_over] do %>
            <div class="round-badge">
              Round {@current_round}/{@rounds_total}
            </div>
          <% end %>
        </div>

        <%!-- LOBBY ─────────────────────────────────────────────────────────────── --%>
        <%= if @room_status == :lobby do %>
          <div class="lobby">
            <h1 class="lobby-title">Lobby</h1>

            <div class="share-box">
              <span class="share-label">Share this code with friends</span>
              <div class="share-code">{@room_code}</div>
            </div>

            <div class="players-list">
              <h3 class="players-title">Players ({map_size(@players)})</h3>
              <%= for {_id, player} <- @players do %>
                <div class="player-row">
                  <span class="player-name">
                    {player.name}
                    <%= if player.id == @host_id do %>
                      <span class="host-badge">HOST</span>
                    <% end %>
                  </span>
                  <span class={["ready-chip", player.ready && "ready-chip--ready"]}>
                    {if player.ready, do: "Ready ✓", else: "Not Ready"}
                  </span>
                </div>
              <% end %>
            </div>

            <%= if @player_id == @host_id do %>
              <div class="rounds-selector">
                <label class="rounds-label">Rounds</label>
                <div class="rounds-controls">
                  <button
                    phx-click="set_rounds"
                    phx-value-rounds={max(1, @rounds_total - 1)}
                    class="rounds-btn"
                  >−</button>
                  <span class="rounds-value">{@rounds_total}</span>
                  <button
                    phx-click="set_rounds"
                    phx-value-rounds={min(10, @rounds_total + 1)}
                    class="rounds-btn"
                  >+</button>
                </div>
              </div>

              <button phx-click="toggle_ready" class={["btn-ready", get_my_ready(assigns) && "btn-ready--active"]}>
                {if get_my_ready(assigns), do: "✓ Ready!", else: "Click to Ready Up"}
              </button>

              <button
                phx-click="start_game"
                class="btn-primary"
                disabled={not all_ready?(@players)}
              >
                {if all_ready?(@players), do: "Start Game!", else: "Waiting for all players to ready up…"}
              </button>
            <% else %>
              <button phx-click="toggle_ready" class={["btn-ready", get_my_ready(assigns) && "btn-ready--active"]}>
                {if get_my_ready(assigns), do: "✓ Ready!", else: "Click to Ready Up"}
              </button>
            <% end %>
          </div>

        <%!-- PLAYING ─────────────────────────────────────────────────────────────── --%>
        <% end %>
        <%= if @room_status == :playing do %>
          <div class="game-layout">
            <div class="board-area">
              <div id="wordle-board" class="wordle-board">
                <%= for row <- 0..5 do %>
                  <div class="board-row">
                    <%= for col <- 0..4 do %>
                      <div class={board_tile_class(row, col, assigns)}>
                        {board_tile_letter(row, col, assigns)}
                      </div>
                    <% end %>
                  </div>
                <% end %>
              </div>

              <div class="input-area">
                <%= if @input_error do %>
                  <div class="input-error">{@input_error}</div>
                <% end %>
                <%= if @my_completed do %>
                  <div class="completed-msg">🎉 Solved!</div>
                <% end %>
                <%= if @my_gave_up do %>
                  <div class="failed-msg">Out of guesses</div>
                <% end %>
              </div>

              <%!-- Keyboard --%>
              <%= if not @my_completed && not @my_gave_up do %>
                <div class="keyboard">
                  <%= for row <- keyboard_rows() do %>
                    <div class="keyboard-row">
                      <%= for key <- row do %>
                        <button
                          id={"key-#{key}"}
                          phx-click="key_pressed"
                          phx-value-key={key}
                          class={keyboard_key_class(key, @keyboard_state)}
                        >
                          {key}
                        </button>
                      <% end %>
                    </div>
                  <% end %>
                </div>
              <% end %>
            </div>

            <%!-- Opponents panel --%>
            <div class="opponents-panel">
              <h3 class="opponents-title">Players</h3>
              <%= for {_id, player} <- @players do %>
                <div class={["opponent-card", player.id == @player_id && "opponent-card--me"]}>
                  <div class="opponent-name">
                    {player.name}
                    <%= if player.id == @player_id do %>
                      <span class="you-badge">YOU</span>
                    <% end %>
                  </div>
                  <div class="opponent-status">
                    <%= cond do %>
                      <% player.completed -> %>
                        <span class="status-done">✓ Solved!</span>
                      <% player.gave_up -> %>
                        <span class="status-failed">✗ Failed</span>
                      <% true -> %>
                        <span class="status-playing">
                          {Map.get(player, :tries_used, length(player.guesses))}/6 guesses
                        </span>
                    <% end %>
                  </div>
                  <div class="mini-tiles">
                    <%= for i <- 1..6 do %>
                      <div class={mini_tile_class(player, i)}></div>
                    <% end %>
                  </div>
                </div>
              <% end %>
            </div>
          </div>

        <%!-- ROUND RESULTS ─────────────────────────────────────────────────────── --%>
        <% end %>
        <%= if @room_status == :round_results && @current_round_results do %>
          <div class="results-screen">
            <div class="results-word">
              The word was
              <span class="word-reveal">
                <%= for letter <- String.graphemes(String.upcase(@round_word || "?????")) do %>
                  <span class="word-letter">{letter}</span>
                <% end %>
              </span>
            </div>

            <div class="results-table">
              <div class="results-header">
                <span>Player</span>
                <span>Guesses</span>
                <span>Time</span>
                <span>Points</span>
              </div>
              <%= for r <- @current_round_results.player_results do %>
                <div class={["results-row", r.player_id == @player_id && "results-row--me"]}>
                  <span class="result-name">{r.player_name}</span>
                  <span class="result-guesses">
                    {if r.completed, do: "#{r.guesses_used}/6", else: "—"}
                  </span>
                  <span class="result-time">
                    {if r.completed && r.completion_time, do: format_time(r.completion_time), else: "—"}
                  </span>
                  <span class="result-score">{Map.get(@scores, r.player_id, 0)} pts</span>
                </div>
              <% end %>
            </div>

            <div class="scores-total">
              <h3>Total Scores</h3>
              <%= for {id, score} <- Enum.sort_by(@scores, fn {_, s} -> s end, :desc) do %>
                <% player = Map.get(@players, id, %{name: "?"}) %>
                <div class={["score-row", id == @player_id && "score-row--me"]}>
                  <span>{player.name}</span>
                  <span class="score-pts">{score} pts</span>
                </div>
              <% end %>
            </div>

            <%= if @player_id == @host_id do %>
              <button phx-click="next_round" class="btn-primary">
                {if @current_round >= @rounds_total, do: "See Final Results →", else: "Next Round →"}
              </button>
            <% else %>
              <p class="waiting-host">Waiting for host to continue…</p>
            <% end %>
          </div>

        <%!-- GAME OVER ─────────────────────────────────────────────────────────── --%>
        <% end %>
        <%= if @room_status == :game_over && @final_results do %>
          <div class="gameover-screen">
            <h1 class="gameover-title">Game Over!</h1>

            <div class="podium">
              <%= for {result, idx} <- Enum.with_index(@final_results) do %>
                <div class={["podium-entry", "podium-#{idx + 1}"]}>
                  <div class="podium-rank">{idx + 1}</div>
                  <div class="podium-name">{result.player_name}</div>
                  <div class="podium-score">{result.score} pts</div>
                  <%= if idx == 0 do %>
                    <div class="podium-crown">👑</div>
                  <% end %>
                </div>
              <% end %>
            </div>

            <%= if @player_id == @host_id do %>
              <button phx-click="play_again" class="btn-primary">
                Play Again
              </button>
            <% else %>
              <p class="waiting-host">Waiting for host to start a new game…</p>
            <% end %>
          </div>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  # ── Private Helpers ──────────────────────────────────────────────────────────

  defp assign_defaults(socket) do
    socket
    |> assign(:room_status, :loading)
    |> assign(:host_id, nil)
    |> assign(:players, %{})
    |> assign(:scores, %{})
    |> assign(:rounds_total, 3)
    |> assign(:current_round, 0)
    |> assign(:my_guesses, [])
    |> assign(:my_results, [])
    |> assign(:my_completed, false)
    |> assign(:my_gave_up, false)
    |> assign(:guess_input, "")
    |> assign(:input_error, nil)
    |> assign(:keyboard_state, %{})
    |> assign(:time_remaining, @round_duration_sec)
    |> assign(:tick_ref, nil)
    |> assign(:round_word, nil)
    |> assign(:current_round_results, nil)
    |> assign(:final_results, nil)
    |> assign(:current_word_hint, nil)
  end

  defp sync_state(socket, state) do
    player_id = socket.assigns.player_id
    my = Map.get(state.players, player_id, %{guesses: [], results: [], completed: false, gave_up: false})

    socket
    |> assign(:room_status, state.status)
    |> assign(:host_id, state.host_id)
    |> assign(:players, state.players)
    |> assign(:scores, state.scores)
    |> assign(:rounds_total, state.rounds_total)
    |> assign(:current_round, state.current_round)
    |> assign(:my_guesses, Map.get(my, :guesses, []))
    |> assign(:my_results, Map.get(my, :results, []))
    |> assign(:my_completed, Map.get(my, :completed, false))
    |> assign(:my_gave_up, Map.get(my, :gave_up, false))
    |> assign(:keyboard_state, compute_keyboard_state(Map.get(my, :guesses, []), Map.get(my, :results, [])))
  end

  defp maybe_start_tick(socket, state) do
    if state.status == :playing && state.round_start_time do
      elapsed = DateTime.diff(DateTime.utc_now(), state.round_start_time, :second)
      remaining = max(0, @round_duration_sec - elapsed)

      socket
      |> assign(:time_remaining, remaining)
      |> start_tick()
    else
      socket
    end
  end

  defp start_tick(socket) do
    if socket.assigns[:tick_ref], do: Process.cancel_timer(socket.assigns.tick_ref)
    ref = Process.send_after(self(), :tick, 1000)
    assign(socket, :tick_ref, ref)
  end

  defp stop_tick(socket) do
    if socket.assigns[:tick_ref], do: Process.cancel_timer(socket.assigns.tick_ref)
    assign(socket, :tick_ref, nil)
  end

  defp reset_player_round_states(socket) do
    players =
      Map.new(socket.assigns.players, fn {id, p} ->
        {id, Map.merge(p, %{completed: false, gave_up: false, tries_used: 0})}
      end)

    assign(socket, :players, players)
  end

  defp all_ready?(players) when map_size(players) == 0, do: false

  defp all_ready?(players) do
    Enum.all?(players, fn {_, p} -> p.ready end)
  end

  defp get_my_ready(assigns) do
    case Map.get(assigns.players, assigns.player_id) do
      nil -> false
      player -> player.ready
    end
  end

  defp compute_keyboard_state(guesses, results) do
    Enum.zip(guesses, results)
    |> Enum.flat_map(fn {guess, result} ->
      Enum.zip(String.graphemes(guess), result)
    end)
    |> Enum.reduce(%{}, fn {letter, status}, acc ->
      existing = Map.get(acc, letter, :unused)
      Map.put(acc, letter, best_status(existing, status))
    end)
  end

  defp best_status(a, b) do
    rank = %{green: 3, yellow: 2, gray: 1, unused: 0}
    if Map.get(rank, a, 0) >= Map.get(rank, b, 0), do: a, else: b
  end

  defp keyboard_rows do
    [
      ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
      ["A", "S", "D", "F", "G", "H", "J", "K", "L"],
      ["↵", "Z", "X", "C", "V", "B", "N", "M", "⌫"]
    ]
  end

  defp keyboard_key_class(key, keyboard_state) do
    letter = String.downcase(key)
    status = Map.get(keyboard_state, letter, :unused)
    wide = key in ["↵", "⌫"]

    base = "kb-key"
    status_class = "kb-#{status}"
    wide_class = if wide, do: "kb-wide", else: ""

    [base, status_class, wide_class]
  end

  defp board_tile_class(row, col, assigns) do
    guesses = assigns.my_guesses
    results = assigns.my_results
    input = assigns.guess_input
    current_row = length(guesses)

    cond do
      row < current_row ->
        # Submitted row
        result = Enum.at(results, row, [])
        status = Enum.at(result, col, :empty)
        "tile tile-#{status} tile-revealed"

      row == current_row && !assigns.my_completed && !assigns.my_gave_up ->
        # Current input row
        letter = Enum.at(String.graphemes(input), col)

        if letter do
          "tile tile-active tile-filled"
        else
          "tile tile-empty"
        end

      true ->
        "tile tile-empty"
    end
  end

  defp board_tile_letter(row, col, assigns) do
    guesses = assigns.my_guesses
    input = assigns.guess_input
    current_row = length(guesses)

    cond do
      row < current_row ->
        guess = Enum.at(guesses, row, "")
        guess |> String.graphemes() |> Enum.at(col, "") |> String.upcase()

      row == current_row && !assigns.my_completed && !assigns.my_gave_up ->
        input |> String.graphemes() |> Enum.at(col, "") |> String.upcase()

      true ->
        ""
    end
  end

  defp mini_tile_class(player, tile_num) do
    cond do
      player.completed && tile_num == 1 -> "mini-tile mini-green"
      player.completed -> "mini-tile mini-gray-light"
      player.gave_up -> "mini-tile mini-red"
      Map.get(player, :tries_used, length(player.guesses)) >= tile_num -> "mini-tile mini-used"
      true -> "mini-tile mini-empty"
    end
  end

  defp format_time(ms) when is_integer(ms) do
    secs = div(ms, 1000)
    ms_part = rem(ms, 1000)
    "#{secs}.#{String.pad_leading("#{div(ms_part, 100)}", 1, "0")}s"
  end

  defp format_time(_), do: "—"
end
