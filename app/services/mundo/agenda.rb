# frozen_string_literal: true

class Mundo
  # A AGENDA do mundo (09/10; L0.4, plano B1): quem trata cada tipo de evento.
  #
  # Um handler é um módulo com `call(evento, momento)`. O `momento` é o do MINUTO DO EVENTO (`Relogio.momento`): é o
  # "agora" do jogo, e o handler nunca lê o relógio da máquina nem sorteia por conta própria (plano D11; o dado vem
  # do `Dados::Fonte`, L0.6). Ele devolve o resultado (um Hash, gravado no evento) e pode marcar os eventos seguintes
  # pelo `Agenda::Marca`, na mesma transação.
  module Agenda
    # o nome da constante, e não ela, para o autoload achar o handler na hora
    TIPOS = {
      'sino' => 'Mundo::Agenda::Sino',
      'sistemico' => 'Mundo::Agenda::Sistemico',
      # a sobrevivência (L1.11): a virada do dia de cada sobrevivente, às 4h (§4.15) e a hora gelada enquanto online
      'virada_do_dia' => 'Mundo::Agenda::ViradaDoDia',
      'hora_gelada' => 'Mundo::Agenda::HoraGelada',
      # a saúde (L1.14): os testes contra a morte de quem caiu e a volta de quem morreu
      'contra_a_morte' => 'Mundo::Agenda::ContraAMorte',
      'retorno' => 'Mundo::Agenda::Retorno',
      # a coleta e o crafting pessoal (L1.12): a volta do coletável e a entrega do que se fabricou
      'regenera' => 'Mundo::Agenda::Regenera',
      'repovoa' => 'Mundo::Agenda::Repovoa',
      'fabrica' => 'Mundo::Agenda::Fabrica',
      # o herói ocupado por N minutos de jogo (o abate da carcaça, C4): sem efeito, só a marca que `ColetaNoMundo.ocupado!` lê
      'ocupa' => 'Mundo::Agenda::Ocupa',
      # a armadilha de caça armada (C4): a cada hora de jogo, o bicho que cai ou o preso que tenta escapar
      'armadilha' => 'Mundo::Agenda::Armadilha',
      # a fogueira e o abrigo (L1.13): o fim do combustível e o clima (a chuva, o vento; o L1.9 os gera pela semente)
      'fogueira_apaga' => 'Mundo::Agenda::FogueiraApaga',
      # a tocha que queima (DD-186): o fim da chama na mão de quem a acendeu
      'tocha_apaga' => 'Mundo::Agenda::TochaApaga',
      # a tocha de poste da paliçada (R4): o fim das 8 h de luz
      'tocha_de_poste_apaga' => 'Mundo::Agenda::TochaDePosteApaga',
      # as oficinas dos artesãos (R7): o lote de 8 h por dia (começa às 6h, entrega 8 h depois)
      'lote_do_oficio' => 'Mundo::Agenda::LoteDoOficio',
      'clima' => 'Mundo::Agenda::Clima',
    }.freeze

    # NO MESMO MINUTO, quem muda o que os outros leem vem antes (a revisão do L1.9): o fim da chuva antes da hora gelada
    # e da virada, que leem o molhado que ele deixa. Os outros tipos, depois, na ordem em que se marcaram (o `id`). A
    # ordem não depende de quem foi marcado primeiro (`Avanca.proximo`).
    PRIMEIROS_NO_MINUTO = %w[clima].freeze

    # a ordem do tipo dentro do minuto, em SQL (0 os primeiros, 1 os outros)
    def self.ordem_no_minuto
      Arel.sql(Evento.sanitize_sql_array(['CASE WHEN tipo IN (?) THEN 0 ELSE 1 END', PRIMEIROS_NO_MINUTO]))
    end

    def self.handler(tipo)
      nome = TIPOS[tipo.to_s]
      raise ArgumentError, "tipo de evento desconhecido: #{tipo.inspect}" unless nome

      nome.constantize
    end
  end
end
