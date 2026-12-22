defmodule Exirc.IRC.Message do
  @moduledoc """
  Structured representation of a parsed IRC message.
  """

  @type t :: %__MODULE__{
          tags: %{optional(String.t()) => String.t()},
          prefix: String.t() | nil,
          command: String.t(),
          params: [String.t()]
        }

  defstruct tags: %{}, prefix: nil, command: nil, params: []
end
