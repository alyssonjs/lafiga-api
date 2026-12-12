# frozen_string_literal: true

class Mundo
  module Agenda
    # A ENTREGA do crafting pessoal (L1.12; `sobrevivencia.md` §4.10): o item fabricado entra no inventário quando passa
    # o `tempo_s` da receita (em segundos reais, no fator do mundo). Os ingredientes já saíram no pedido.
    #
    # `dados`: `sobrevivente_id`, `sai` ({ api_index => n }), `gastou` e `desde` (o minuto do pedido).
    module Fabrica
      module_function

      TIPO = 'fabrica'

      def call(evento, _momento)
        d = evento.dados
        sobrevivente = Sobrevivente.find_by(id: d['sobrevivente_id'])
        return { 'sobrevivente_id' => d['sobrevivente_id'], 'ignorado' => true } unless sobrevivente

        Sobreviventes::ColetaNoMundo.entrega!(sobrevivente, d['sai'], minuto: evento.minuto)
        { 'sobrevivente_id' => sobrevivente.id, 'entregue' => d['sai'] }
      end
    end
  end
end
