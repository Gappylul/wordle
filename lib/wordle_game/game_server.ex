defmodule WordleGame.GameServer do
  use GenServer
  require Logger
  alias WordleGame.Game

  @max_guesses 6
  @round_duration_ms 90_000
  @round_duration_sec 90

  # ── Public API ──────────────────────────────────────────────────────────────

  def start_link(room_code) do
    GenServer.start_link(__MODULE__, room_code, name: via(room_code))
  end

  def room_exists?(room_code) do
    case Registry.lookup(WordleGame.GameRegistry, room_code) do
      [] -> false
      _ -> true
    end
  end

  def get_public_state(room_code) do
    GenServer.call(via(room_code), :get_public_state)
  end

  def join(room_code, player_id, player_name) do
    GenServer.call(via(room_code), {:join, player_id, player_name})
  end

  def leave(room_code, player_id) do
    GenServer.cast(via(room_code), {:leave, player_id})
  end

  def set_ready(room_code, player_id, ready) do
    GenServer.cast(via(room_code), {:set_ready, player_id, ready})
  end

  def set_rounds(room_code, rounds) do
    GenServer.cast(via(room_code), {:set_rounds, rounds})
  end

  def start_game(room_code) do
    GenServer.cast(via(room_code), :start_game)
  end

  def submit_guess(room_code, player_id, guess) do
    GenServer.call(via(room_code), {:submit_guess, player_id, guess})
  end

  def next_round(room_code) do
    GenServer.cast(via(room_code), :next_round)
  end

  def reset_to_lobby(room_code) do
    GenServer.cast(via(room_code), :reset_to_lobby)
  end

  def round_duration_sec, do: @round_duration_sec

  # ── Callbacks ───────────────────────────────────────────────────────────────

  def init(room_code) do
    state = %{
      room_code: room_code,
      host_id: nil,
      status: :lobby,
      rounds_total: 3,
      current_round: 0,
      current_word: nil,
      round_start_time: nil,
      round_timer_ref: nil,
      players: %{},
      scores: %{},
      round_history: []
    }

    {:ok, state}
  end

  def handle_call(:get_public_state, _from, state) do
    public = Map.put(state, :current_word, nil)
    {:reply, public, state}
  end

  def handle_call({:join, player_id, player_name}, _from, state) do
    cond do
      Map.has_key?(state.players, player_id) ->
        # Reconnect: return current state without re-announcing
        {:reply, {:ok, Map.put(state, :current_word, nil)}, state}

      state.status != :lobby ->
        {:reply, {:error, :game_in_progress}, state}

      true ->
        player = new_player(player_id, player_name)
        players = Map.put(state.players, player_id, player)
        scores = Map.put_new(state.scores, player_id, 0)
        host_id = state.host_id || player_id

        new_state = %{state | players: players, scores: scores, host_id: host_id}
        broadcast(state.room_code, {:player_joined, player, host_id})
        {:reply, {:ok, Map.put(new_state, :current_word, nil)}, new_state}
    end
  end

  def handle_call({:submit_guess, player_id, guess}, _from, state) do
    player = Map.get(state.players, player_id)

    cond do
      state.status != :playing ->
        {:reply, {:error, :not_playing}, state}

      is_nil(player) ->
        {:reply, {:error, :not_found}, state}

      player.completed || player.gave_up ->
        {:reply, {:error, :already_done}, state}

      length(player.guesses) >= @max_guesses ->
        {:reply, {:error, :no_more_guesses}, state}

      not Game.valid_word?(guess) ->
        {:reply, {:error, :invalid_word}, state}

      true ->
        result = Game.check_guess(guess, state.current_word)
        elapsed_ms = DateTime.diff(DateTime.utc_now(), state.round_start_time, :millisecond)
        completed = String.downcase(guess) == state.current_word

        player =
          player
          |> Map.put(:guesses, player.guesses ++ [String.downcase(guess)])
          |> Map.put(:results, player.results ++ [result])

        player =
          cond do
            completed ->
              %{player | completed: true, completion_time: elapsed_ms}

            length(player.guesses) >= @max_guesses ->
              %{player | gave_up: true}

            true ->
              player
          end

        players = Map.put(state.players, player_id, player)
        new_state = %{state | players: players}

        # Only broadcast a status update (not the actual result) so others can't deduce the word
        broadcast(state.room_code, {:player_guessed, player_id, length(player.guesses), player.completed, player.gave_up})

        new_state =
          if all_done?(players) do
            end_round(new_state)
          else
            new_state
          end

        {:reply, {:ok, result}, new_state}
    end
  end

  def handle_cast({:leave, player_id}, state) do
    players = Map.delete(state.players, player_id)

    new_host_id =
      if state.host_id == player_id do
        players |> Map.keys() |> List.first()
      else
        state.host_id
      end

    new_state = %{state | players: players, host_id: new_host_id}
    broadcast(state.room_code, {:player_left, player_id, new_host_id})

    if map_size(players) == 0 do
      {:stop, :normal, new_state}
    else
      {:noreply, new_state}
    end
  end

  def handle_cast({:set_ready, player_id, ready}, state) do
    new_state = put_in(state, [:players, player_id, :ready], ready)
    broadcast(state.room_code, {:player_ready_changed, player_id, ready})
    {:noreply, new_state}
  end

  def handle_cast({:set_rounds, rounds}, state) do
    new_state = %{state | rounds_total: rounds}
    broadcast(state.room_code, {:rounds_updated, rounds})
    {:noreply, new_state}
  end

  def handle_cast(:start_game, state) do
    scores = Map.new(state.players, fn {id, _} -> {id, 0} end)
    new_state = start_round(%{state | scores: scores, current_round: 0})
    {:noreply, new_state}
  end

  def handle_cast(:next_round, state) do
    if state.current_round >= state.rounds_total do
      final = build_final_scores(state)
      new_state = %{state | status: :game_over}
      broadcast(state.room_code, {:game_over, final})
      {:noreply, new_state}
    else
      {:noreply, start_round(state)}
    end
  end

  def handle_cast(:reset_to_lobby, state) do
    if state.round_timer_ref, do: Process.cancel_timer(state.round_timer_ref)

    players =
      Map.new(state.players, fn {id, p} ->
        {id, reset_player(p)}
      end)

    scores = Map.new(state.players, fn {id, _} -> {id, 0} end)

    new_state = %{state |
      status: :lobby,
      current_round: 0,
      current_word: nil,
      round_start_time: nil,
      round_timer_ref: nil,
      players: players,
      scores: scores,
      round_history: []
    }

    broadcast(state.room_code, {:reset_to_lobby, Map.put(new_state, :current_word, nil)})
    {:noreply, new_state}
  end

  def handle_info(:round_timeout, state) do
    if state.status == :playing do
      players =
        Map.new(state.players, fn {id, p} ->
          if p.completed || p.gave_up do
            {id, p}
          else
            {id, %{p | gave_up: true}}
          end
        end)

      {:noreply, end_round(%{state | players: players})}
    else
      {:noreply, state}
    end
  end

  # ── Private helpers ──────────────────────────────────────────────────────────

  defp via(room_code), do: {:via, Registry, {WordleGame.GameRegistry, room_code}}

  defp broadcast(room_code, message) do
    Phoenix.PubSub.broadcast(WordleGame.PubSub, "room:#{room_code}", message)
  end

  defp new_player(id, name) do
    %{
      id: id,
      name: name,
      ready: false,
      guesses: [],
      results: [],
      completed: false,
      completion_time: nil,
      gave_up: false
    }
  end

  defp reset_player(p) do
    %{p | ready: false, guesses: [], results: [], completed: false, completion_time: nil, gave_up: false}
  end

  defp start_round(state) do
    if state.round_timer_ref, do: Process.cancel_timer(state.round_timer_ref)

    word = Game.random_word()
    round_num = state.current_round + 1
    timer_ref = Process.send_after(self(), :round_timeout, @round_duration_ms)

    players = Map.new(state.players, fn {id, p} -> {id, reset_player(p)} end)

    new_state = %{state |
      status: :playing,
      current_round: round_num,
      current_word: word,
      round_start_time: DateTime.utc_now(),
      round_timer_ref: timer_ref,
      players: players
    }

    broadcast(state.room_code, {:round_started, round_num, state.rounds_total, @round_duration_sec})
    new_state
  end

  defp end_round(state) do
    if state.round_timer_ref, do: Process.cancel_timer(state.round_timer_ref)

    completed =
      state.players
      |> Enum.filter(fn {_, p} -> p.completed end)
      |> Enum.sort_by(fn {_, p} -> p.completion_time end)

    scores = state.scores

    # 2 points to fastest solver
    scores =
      case completed do
        [{fastest_id, _} | _] -> Map.update!(scores, fastest_id, &(&1 + 2))
        [] -> scores
      end

    # 1 point to fewest-guesses solver (may be same player → 3 pts total)
    scores =
      case Enum.min_by(completed, fn {_, p} -> length(p.guesses) end, fn -> nil end) do
        nil -> scores
        {fewest_id, _} -> Map.update!(scores, fewest_id, &(&1 + 1))
      end

    player_results =
      Enum.map(state.players, fn {id, p} ->
        %{
          player_id: id,
          player_name: p.name,
          completed: p.completed,
          guesses_used: length(p.guesses),
          completion_time: p.completion_time
        }
      end)
      |> Enum.sort_by(fn r ->
        cond do
          r.completed -> r.completion_time
          true -> 999_999_999
        end
      end)

    round_result = %{
      round: state.current_round,
      word: state.current_word,
      player_results: player_results
    }

    new_state = %{state |
      status: :round_results,
      scores: scores,
      round_history: state.round_history ++ [round_result],
      round_timer_ref: nil
    }

    broadcast(state.room_code, {:round_ended, round_result, scores})
    new_state
  end

  defp all_done?(players) do
    Enum.all?(players, fn {_, p} -> p.completed || p.gave_up end)
  end

  defp build_final_scores(state) do
    state.players
    |> Enum.map(fn {id, p} ->
      %{player_id: id, player_name: p.name, score: Map.get(state.scores, id, 0)}
    end)
    |> Enum.sort_by(& &1.score, :desc)
  end
end
