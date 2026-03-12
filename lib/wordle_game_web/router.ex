defmodule WordleGameWeb.Router do
  use WordleGameWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {WordleGameWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug WordleGameWeb.PlayerSessionPlug
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", WordleGameWeb do
    pipe_through :browser

    live "/", HomeLive, :index
    live "/room/:code", RoomLive, :index
  end
end
