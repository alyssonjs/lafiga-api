# frozen_string_literal: true

class Mundo
  module Agenda
    # O FIM DA TOCHA DE POSTE (R4, DD-188): 8 h de jogo depois de acesa, a peça se apaga e fica sem combustível. Quem a acende
    # marca o evento (`Sobreviventes::Acampamento.acende_tocha!`), com o `apaga_em` na chave: se a tocha foi apagada ou
    # reacesa depois, o `apaga_em` dela mudou e o evento velho não faz nada. É um tipo à parte do `fogueira_apaga` para o
    # feed ("a fogueira apagou") não contar a tocha.
    #
    # `dados`: `battle_map_id`, `bc`, `bl`, `objeto_id` e `apaga_em`. O `bloco_mudou` sai depois do commit.
    module TochaDePosteApaga
      module_function

      TIPO = 'tocha_de_poste_apaga'

      def call(evento, _momento)
        d = evento.dados
        feito = Sobreviventes::Acampamento.apaga_a_tocha_pelo_fim!(
          mapa_id: d['battle_map_id'], bc: d['bc'], bl: d['bl'], objeto_id: d['objeto_id'], apaga_em: d['apaga_em'],
          minuto: evento.minuto,
        )
        d.slice('battle_map_id', 'bc', 'bl', 'objeto_id').merge('fim' => feito.to_s)
      end
    end
  end
end
