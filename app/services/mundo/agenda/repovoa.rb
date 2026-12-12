# frozen_string_literal: true

class Mundo
  module Agenda
    # A volta do bicho esfolado à casa, após os minutos de jogo da espécie.
    module Repovoa
      module_function

      TIPO = 'repovoa'

      def call(evento, _momento)
        dados = evento.dados
        volta = Sobreviventes::CacaNoMundo.devolve!(mapa_id: dados['battle_map_id'], bicho: dados['bicho'],
                                                   minuto: evento.minuto)
        { 'battle_map_id' => dados['battle_map_id'], 'objeto_id' => dados.dig('bicho', 'id'), 'volta' => volta.to_s }
      end
    end
  end
end
