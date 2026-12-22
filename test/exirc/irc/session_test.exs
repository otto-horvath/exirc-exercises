defmodule Exirc.IRC.SessionTest do
  use ExUnit.Case, async: true

  alias Exirc.IRC.Event
  alias Exirc.IRC.Message
  alias Exirc.IRC.MessageParser
  alias Exirc.IRC.Session
  alias Exirc.Test.FakeIRCServer

  @registration [nick: "remo", username: "remo", realname: "Remo the Chameleon"]

  test "answers a server PING with the same token and keeps the session alive" do
    server = FakeIRCServer.listen()
    {:ok, session} = Session.start_link("127.0.0.1", server.port, @registration)
    server = FakeIRCServer.accept(server)

    assert FakeIRCServer.recv_line(server) == "NICK remo"
    assert FakeIRCServer.recv_line(server) == "USER remo 0 * :Remo the Chameleon"
    FakeIRCServer.send_line(server, ":irc.test 001 remo :Welcome to the Test IRC Network remo")

    FakeIRCServer.send_line(server, "PING :session-check-42")

    assert server
           |> FakeIRCServer.recv_line()
           |> MessageParser.parse() == %Message{command: "PONG", params: ["session-check-42"]}

    assert Process.alive?(session)
    GenServer.stop(session)
  end

  test "sends parsed non-PING server messages to the observer" do
    server = FakeIRCServer.listen()

    {:ok, session} =
      Session.start_link("127.0.0.1", server.port, @registration, observer: self())

    server = FakeIRCServer.accept(server)

    assert FakeIRCServer.recv_line(server) == "NICK remo"
    assert FakeIRCServer.recv_line(server) == "USER remo 0 * :Remo the Chameleon"
    FakeIRCServer.send_line(server, ":irc.test 001 remo :Welcome to the Test IRC Network remo")

    notice = ":irc.test NOTICE remo :A message from the server"
    FakeIRCServer.send_line(server, notice)

    assert_receive {:irc_event,
                    %Event{
                      type: :server,
                      message: %Message{
                        prefix: "irc.test",
                        command: "NOTICE",
                        params: ["remo", "A message from the server"]
                      }
                    }}

    assert Process.alive?(session)
    GenServer.stop(session)
  end

  test "dispatches each server message only once across TCP deliveries" do
    server = FakeIRCServer.listen()

    {:ok, session} =
      Session.start_link("127.0.0.1", server.port, @registration, observer: self())

    server = FakeIRCServer.accept(server)

    assert FakeIRCServer.recv_line(server) == "NICK remo"
    assert FakeIRCServer.recv_line(server) == "USER remo 0 * :Remo the Chameleon"
    FakeIRCServer.send_line(server, ":irc.test 001 remo :Welcome to the Test IRC Network remo")

    first_notice = %Message{
      prefix: "irc.test",
      command: "NOTICE",
      params: ["remo", "first"]
    }

    second_notice = %Message{
      prefix: "irc.test",
      command: "NOTICE",
      params: ["remo", "second"]
    }

    FakeIRCServer.send_line(server, ":irc.test NOTICE remo :first")
    assert_receive {:irc_event, %Event{type: :server, message: ^first_notice}}

    FakeIRCServer.send_line(server, ":irc.test NOTICE remo :second")
    assert_receive {:irc_event, %Event{type: :server, message: ^second_notice}}
    refute_receive {:irc_event, %Event{type: :server, message: ^first_notice}}, 50

    GenServer.stop(session)
  end

  test "keeps receiving messages across separate TCP deliveries" do
    server = FakeIRCServer.listen()

    {:ok, session} =
      Session.start_link("127.0.0.1", server.port, @registration, observer: self())

    server = FakeIRCServer.accept(server)

    assert FakeIRCServer.recv_line(server) == "NICK remo"
    assert FakeIRCServer.recv_line(server) == "USER remo 0 * :Remo the Chameleon"
    FakeIRCServer.send_line(server, ":irc.test 001 remo :Welcome to the Test IRC Network remo")

    # Waiting for each notice before sending the next forces separate
    # deliveries. The first may still arrive together with 001, so it takes
    # three to prove that the socket is re-armed after a delivery.
    for text <- ["first", "second", "third"] do
      FakeIRCServer.send_line(server, ":irc.test NOTICE remo :#{text}")

      assert_receive {:irc_event, %Event{type: :server, message: %Message{params: [_, ^text]}}}
    end

    GenServer.stop(session)
  end

  describe "lifecycle" do
    # A crashing session would otherwise take the linked test process with it
    # and hide which expectation failed.
    setup do
      Process.flag(:trap_exit, true)
      server = FakeIRCServer.listen()

      {:ok, session} =
        Session.start_link("127.0.0.1", server.port, @registration, observer: self())

      server = FakeIRCServer.accept(server)
      assert FakeIRCServer.recv_line(server) == "NICK remo"
      assert FakeIRCServer.recv_line(server) == "USER remo 0 * :Remo the Chameleon"

      %{server: server, session: session}
    end

    test "reports server messages while still registering", %{server: server} do
      FakeIRCServer.send_line(server, ":irc.test NOTICE * :*** Looking up your hostname...")

      # 001 has not been sent, so waiting for it must not hold this event back.
      assert next_event() == {:server, "NOTICE"}
    end

    test "survives a realistic welcome burst", %{server: server, session: session} do
      FakeIRCServer.send_raw(server, """
      :irc.test NOTICE * :*** Looking up your hostname...\r
      PING :token\r
      :irc.test 001 remo :Welcome to the Test IRC Network remo\r
      :irc.test 002 remo :Your host is irc.test\r
      :irc.test 005 remo NETWORK=Test CHANTYPES=# :are supported by this server\r
      :irc.test 375 remo :- irc.test Message of the day -\r
      :irc.test 372 remo :- Be nice to chameleons\r
      :irc.test 376 remo :End of /MOTD command\r
      """)

      assert server
             |> FakeIRCServer.recv_line()
             |> MessageParser.parse() == %Message{command: "PONG", params: ["token"]}

      assert for(_ <- 1..7, do: next_event()) == [
               {:server, "NOTICE"},
               {:registered, "001"},
               {:server, "002"},
               {:server, "005"},
               {:server, "375"},
               {:server, "372"},
               {:server, "376"}
             ]

      assert Process.alive?(session)
    end

    # Takes events in arrival order; assert_receive would accept any order.
    defp next_event do
      receive do
        {:irc_event, %Event{type: type, message: message}} -> {type, message.command}
        {:EXIT, _session, {reason, _stacktrace}} -> flunk("session crashed: #{inspect(reason)}")
      after
        500 -> flunk("no event received")
      end
    end
  end
end
