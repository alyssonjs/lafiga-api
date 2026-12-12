# frozen_string_literal: true

class Mundo
  module Agenda
    # O LOTE DO OFÍCIO (R7, 20/10; `roteiro-dos-dias.md` §13): às 6h cada artesão da vila da coluna que tem cama, a oficina posta e
    # comida no depósito passa a `trabalhando` (`comeca`), e 8 h de jogo depois entrega o que fez (`termina`). Quem arma o
    # primeiro `comeca` é a oficina posta (`Sobreviventes::Oficinas.depois_de_posta!`); cada `comeca` marca o do dia seguinte e o
    # `termina` do próprio dia, então a cadeia anda sozinha e a chave (`mapa` + fase + minuto) não duplica.
    #
    # `dados`: `mapa_id` e `fase` (`comeca` ou `termina`). O resultado vai para o feed: `comecou` { lotes, parados } ou
    # `terminou` [{ npc, produto, qtd, grau, … }].
    module LoteDoOficio
      module_function

      TIPO = 'lote_do_oficio'

      def call(evento, _momento)
        d = evento.dados
        mapa = BattleMap.find_by(id: d['mapa_id'])
        return { 'mapa_id' => d['mapa_id'], 'fase' => d['fase'], 'sem_mapa' => true } unless mapa

        { 'mapa_id' => mapa.id, 'fase' => d['fase'] }
          .merge(Sobreviventes::Oficinas.roda!(evento.mundo, mapa, fase: d['fase'], minuto: evento.minuto))
      end
    end
  end
end
