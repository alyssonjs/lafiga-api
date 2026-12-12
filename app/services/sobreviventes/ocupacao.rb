# frozen_string_literal: true

module Sobreviventes
  # O HERÓI OCUPADO por minutos de jogo (doc 52 §6/C4.2): um evento `ocupa` da agenda até o minuto em que acaba. Não avança o
  # relógio do mundo (é compartilhado): só impede o mesmo sobrevivente de abater ou fabricar outra coisa enquanto isso.
  module Ocupacao
    module_function

    def marca!(mundo, sobrevivente, ate:, causa:, desde:)
      Mundo::Agenda::Marca.call(mundo, minuto: ate, tipo: Mundo::Agenda::Ocupa::TIPO,
                                       chave: "#{prefixo(sobrevivente)}#{causa}:min-#{desde}",
                                       dados: { 'sobrevivente_id' => sobrevivente.id, 'causa' => causa, 'desde' => desde })
    end

    # → o minuto em que o herói fica livre (depois de `minuto`), ou nil
    def ate(mundo, sobrevivente, minuto)
      mundo.eventos.pendentes.where(tipo: Mundo::Agenda::Ocupa::TIPO).where('minuto > ?', minuto).where('chave LIKE ?', "#{prefixo(sobrevivente)}%").maximum(:minuto)
    end

    def confere!(mundo, sobrevivente, minuto)
      livre = ate(mundo, sobrevivente, minuto)
      raise Coleta::Recusa, "o herói está ocupado até o minuto #{livre}" if livre
    end

    def prefixo(sobrevivente)
      "#{Mundo::Agenda::Ocupa::TIPO}:sob-#{sobrevivente.id}:"
    end
  end
end
