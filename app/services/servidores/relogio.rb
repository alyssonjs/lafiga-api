# frozen_string_literal: true

module Servidores
  # O RELÓGIO NO SNAPSHOT (doc 28, MW6): a âncora do mundo do servidor, o agora da máquina e o minuto de jogo. A tela
  # que entra, ou que pulou uma versão, reacerta o desvio por aqui (o mesmo `relogio` do `Servidor#para_api`), e as
  # telas do mesmo servidor ficam no mesmo minuto (±1).
  module Relogio
    module_function

    def do_servidor(servidor, agora: Time.current)
      mundo = servidor.respond_to?(:mundo) ? servidor.mundo : nil
      return nil unless mundo

      { ancora: mundo.para_api, agora_servidor: agora.utc.iso8601(3), minuto: mundo.minuto_em(agora) }
    end
  end
end
