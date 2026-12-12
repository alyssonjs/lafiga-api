# frozen_string_literal: true

class Mundo
  module Agenda
    # A VOLTA do coletável (L1.12; `sobrevivencia.md` §4.9 e §9; adianta a conta do L2.2): o graveto, a pedra e a lenha
    # que sumiram voltam ao bloco; o arbusto colhido volta a ter fibra ou fruta. O minuto da volta é o da coleta mais o
    # `volta_min` do coletável (`config/mundo/coleta.json`), marcado por quem coletou.
    #
    # Só depende dos dados (o objeto como era, o modo e o minuto da coleta): reprocessar não muda nada, e a volta de uma
    # coleta antiga não mexe no que foi colhido de novo depois (plano D11). O `bloco_mudou` sai depois do commit.
    #
    # `dados`: `battle_map_id`, `bc`, `bl`, `modo` (`some` ou `colhido`), `colhido_em` e `objeto`.
    module Regenera
      module_function

      TIPO = 'regenera'

      def call(evento, _momento)
        d = evento.dados
        volta = Sobreviventes::ColetaNoMundo.devolve!(
          mapa_id: d['battle_map_id'], bc: d['bc'], bl: d['bl'], objeto: d['objeto'], modo: d['modo'],
          colhido_em: d['colhido_em'],
        )
        { 'battle_map_id' => d['battle_map_id'], 'bc' => d['bc'], 'bl' => d['bl'], 'objeto_id' => d.dig('objeto', 'id'),
          'volta' => volta.to_s }
      end
    end
  end
end
