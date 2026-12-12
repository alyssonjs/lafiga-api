# frozen_string_literal: true

class Mundo
  module Agenda
    # Um PASSO da armadilha de caça (doc 52 C4, lote C): a cada hora de jogo a peça armada deixa passar um bicho (a salvaguarda
    # de DES CD 13) ou o preso tenta escapar (FOR CD 13). As contas são do `Sobreviventes::ArmadilhaDeCaca.passo!`: os dados vêm
    # da fonte `hmac` pela chave do evento e reprocessar devolve o mesmo (o `ultimo` da peça). `dados`: `battle_map_id`, `peca_id`,
    # `col`, `lin` e `armada_em` (a geração da peça: recolher e armar de novo invalida o evento velho).
    module Armadilha
      module_function

      TIPO = 'armadilha'

      def call(evento, _momento)
        Sobreviventes::ArmadilhaDeCaca.passo!(evento)
      end
    end
  end
end
