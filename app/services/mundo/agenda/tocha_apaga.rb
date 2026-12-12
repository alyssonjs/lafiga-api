# frozen_string_literal: true

class Mundo
  module Agenda
    # O FIM DA TOCHA na mão (DD-186; `sobrevivencia.md` §4.10): no `queima_ate`, a tocha acesa se apaga e some (1 unidade do
    # inventário, sem resto) e a mão fica livre. Quem a veste marca o evento (`Sobreviventes::Equipamento.vestir!`), com o
    # `queima_ate` na chave: se a tocha foi tirada da mão (guardando o resto), apagada pela chuva ou reacesa depois, o
    # `queima_ate` dela mudou e o evento velho não faz nada.
    #
    # `dados`: `sobrevivente_id` e `queima_ate`. O resultado leva o `fim` (`apagou` ou `ja_mudou`) para o feed do cliente.
    module TochaApaga
      module_function

      TIPO = 'tocha_apaga'

      def call(evento, _momento)
        d = evento.dados
        feito = Sobreviventes::Equipamento.apaga_pelo_fim!(sobrevivente_id: d['sobrevivente_id'], queima_ate: d['queima_ate'])
        { 'sobrevivente_id' => d['sobrevivente_id'], 'fim' => feito.to_s }
      end
    end
  end
end
