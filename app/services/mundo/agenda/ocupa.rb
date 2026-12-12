# frozen_string_literal: true

class Mundo
  module Agenda
    # O HERÓI OCUPADO (doc 52 §6 e C4.2: "o abate gasta os minutos do relógio; durante isso o herói está ocupado"). Não muda
    # nada no vencimento: enquanto o evento está pendente, `ColetaNoMundo.ocupado!` recusa outro abate ou fabricação do
    # mesmo sobrevivente. `dados`: `sobrevivente_id`, `causa` e `desde`.
    module Ocupa
      module_function

      TIPO = 'ocupa'

      def call(evento, _momento)
        evento.dados.slice('sobrevivente_id', 'causa')
      end
    end
  end
end
