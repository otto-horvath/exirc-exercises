defmodule Exirc.IRC.Connection do
  @moduledoc """
  A connection to an IRC server that sends and receives IRC messages.

  The connection owns the socket and the framing state; protocol flows such as
  registration are built on top of it.
  """
  alias Exirc.IRC.MessageParser
  alias Exirc.IRC.MessageFraming
  alias Exirc.IRC.MessageFormatter
  alias Exirc.IRC.Message

  # The socket and any received bytes that do not yet form a complete IRC
  # message.
  @type t :: %__MODULE__{
          socket: :gen_tcp.socket(),
          buffer: binary(),
          messages: [binary()]
        }

  defstruct [:socket, buffer: "", messages: []]

  @doc """
  Opens a connection to `host` and `port`.
  """
  @spec connect(String.t(), :inet.port_number()) :: {:ok, t()} | {:error, term()}
  def connect(host, port) do
    case :gen_tcp.connect(String.to_charlist(host), port, [:binary, active: false]) do
      {:ok, socket} ->
        {:ok, %__MODULE__{socket: socket}}

      error ->
        error
    end
  end

  @spec close(t()) :: :ok
  def close(%__MODULE__{socket: socket}), do: :gen_tcp.close(socket)

  @doc """
  Asks for the next chunk of bytes as one `{:tcp, socket, bytes}` message to
  the process that owns the socket.

  Call it again after handling each chunk; until then the socket stays silent.
  """
  @spec activate(t()) :: :ok | {:error, term()}
  def activate(%__MODULE__{socket: socket}), do: :inet.setopts(socket, active: :once)

  @doc """
  Sends one IRC message to the server.
  """
  @spec send_message(t(), Message.t()) :: {:ok, t()} | {:error, term()}
  def send_message(%__MODULE__{} = connection, %Message{} = message) do
    line =
      message
      |> MessageFormatter.format()

    case :gen_tcp.send(connection.socket, line) do
      :ok -> {:ok, connection}
      other -> other
    end
  end

  @doc """
  Receives the next IRC message from the server, waiting for more bytes when
  no complete message is available yet.
  """
  @spec recv_message(t(), timeout()) :: {:ok, t(), Message.t()} | {:error, term()}
  def recv_message(connection, timeout \\ :infinity)

  def recv_message(%__MODULE__{messages: []} = connection, timeout) do
    case :gen_tcp.recv(connection.socket, 0, timeout) do
      {:ok, raw_bytes} ->
        {messages, buffer} = MessageFraming.feed(connection.buffer, raw_bytes)
        recv_message(%__MODULE__{connection | messages: messages, buffer: buffer}, timeout)

      error ->
        error
    end
  end

  def recv_message(%__MODULE__{messages: [raw_message | messages]} = connection, _timeout) do
    message = MessageParser.parse(raw_message)
    {:ok, %__MODULE__{connection | messages: messages}, message}
  end
end
