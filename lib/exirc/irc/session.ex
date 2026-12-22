defmodule Exirc.IRC.Session do
  use GenServer

  alias Exirc.IRC.Event
  alias Exirc.IRC.MessageParser
  alias Exirc.IRC.MessageFraming
  alias Exirc.IRC.Message
  alias Exirc.IRC.Registration
  alias Exirc.IRC.Connection

  @impl true
  def init(%{host: host, port: port, params: params, observer: observer}) do
    {:ok, connection} = Connection.connect(host, port)

    state = %{
      phase: :connecting,
      connection: connection,
      observer: observer,
      registration: Map.new(params)
    }

    {:ok, state, {:continue, :register}}
  end

  @impl true
  def handle_continue(:register, %{connection: connection} = state) do
    {registration, state} = Map.pop!(state, :registration)

    case send_messages(connection, Registration.messages(registration)) do
      :ok ->
        Connection.activate(connection)
        {:noreply, %{state | phase: :registering}}

      {:error, reason} ->
        {:stop, {:registration_failed, reason}, state}
    end
  end

  @impl true
  def handle_info({:tcp, _socket, bytes}, %{connection: %Connection{} = connection} = state) do
    {lines, buffer} = MessageFraming.feed(connection.buffer, bytes)
    state = %{state | connection: %Connection{connection | buffer: buffer}}

    state =
      lines
      |> Enum.map(&MessageParser.parse/1)
      |> Enum.reduce(state, &handle_irc_message/2)

    Connection.activate(state.connection)

    {:noreply, state}
  end

  defp send_messages(connection, messages) do
    Enum.reduce_while(messages, :ok, fn message, :ok ->
      case Connection.send_message(connection, message) do
        {:ok, _connection} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  # Each clause handles one message and returns the state for the next one.
  defp handle_irc_message(%Message{command: "PING", params: params}, state) do
    Connection.send_message(state.connection, %Message{command: "PONG", params: params})
    state
  end

  defp handle_irc_message(%Message{command: "001"} = message, %{phase: :registering} = state) do
    notify(state.observer, %Event{type: :registered, message: message})
    %{state | phase: :ready}
  end

  defp handle_irc_message(%Message{} = message, state) do
    notify(state.observer, %Event{type: :server, message: message})
    state
  end

  defp notify(nil, _event), do: :ok
  defp notify(observer, event), do: send(observer, {:irc_event, event})

  @spec start_link(
          String.t(),
          :inet.port_number(),
          Registration.registration() | keyword(),
          observer: pid() | nil
        ) :: GenServer.on_start()
  def start_link(host, port, params, opts \\ [])

  def start_link(host, port, params, opts) do
    observer = Keyword.get(opts, :observer)

    GenServer.start_link(__MODULE__, %{host: host, port: port, params: params, observer: observer})
  end
end
