defmodule Exirc.IRC.Event do
  @moduledoc """
  Something that happened on an IRC session, as reported to its observer.

  Observers receive `{:irc_event, %Event{}}`. The types are:

    * `:registered` - the server accepted the registration (`001`)
    * `:server` - any other server message, for the server log

  `message` is the IRC message behind the event, or `nil` when the event does
  not come from one.
  """

  alias Exirc.IRC.Message

  @type t :: %__MODULE__{
          type: :registered | :server,
          message: Message.t() | nil
        }

  @enforce_keys [:type]
  defstruct [:type, :message]
end
