defmodule App.Settings.Setting do
  @moduledoc "Uma configuração do skeleton-app-vision (chave e valor), editável pela tela de Configurações."
  use Ecto.Schema

  @primary_key {:key, :string, autogenerate: false}
  schema "settings" do
    field :value, :string
  end
end
