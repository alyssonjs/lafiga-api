# frozen_string_literal: true

class Mundo
  module Agenda
    # O FIM DO COMBUSTÍVEL da fogueira (L1.13; `sobrevivencia.md` §4.11): no `apaga_em`, a fogueira se apaga com 0. Quem a
    # acende ou alimenta marca o evento (`Sobreviventes::Acampamento.marca_o_fim_do_fogo!`), com o `apaga_em` na chave: se
    # a fogueira foi alimentada, reacendida ou apagada depois, o `apaga_em` dela mudou e o evento velho não faz nada.
    #
    # `dados`: `battle_map_id`, `bc`, `bl`, `objeto_id` e `apaga_em`. O `bloco_mudou` sai depois do commit.
    module FogueiraApaga
      module_function

      TIPO = 'fogueira_apaga'

      def call(evento, _momento)
        d = evento.dados
        feito = Sobreviventes::Acampamento.apaga_pelo_fim!(
          mapa_id: d['battle_map_id'], bc: d['bc'], bl: d['bl'], objeto_id: d['objeto_id'], apaga_em: d['apaga_em'],
          minuto: evento.minuto,
        )
        d.slice('battle_map_id', 'bc', 'bl', 'objeto_id').merge('fim' => feito.to_s)
      end
    end
  end
end
