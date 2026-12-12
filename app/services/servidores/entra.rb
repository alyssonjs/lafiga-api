# frozen_string_literal: true

module Servidores
  # Entrar no servidor pelo código (DD-138). O dono e quem já entrou voltam sem erro; a linha do servidor fica travada
  # durante a conta, para duas entradas ao mesmo tempo não passarem do limite (como em `Vilas::Entra`).
  #
  # Devolve `[servidor, entrou_agora?, erro]`; o erro é `:nao_existe` ou `:cheio`.
  module Entra
    module_function

    def call(user:, codigo:)
      servidor = Servidor.find_by(codigo: Servidor.normaliza_codigo(codigo))
      return [nil, false, :nao_existe] unless servidor

      servidor.with_lock do
        return [servidor, false, nil] if servidor.membro?(user)
        return [nil, false, :cheio] if servidor.contas >= Servidor::LIMITE_DE_CONTAS

        servidor.participantes.create!(user: user)
        [servidor, true, nil]
      end
    end
  end
end
