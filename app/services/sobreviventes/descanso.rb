# frozen_string_literal: true

module Sobreviventes
  # O DESCANSO LONGO do sobrevivente (L1.11; `sobrevivencia.md` §4.2 e §4.6): deitar começa; o descanso fecha quando as
  # 8 h de jogo passam, na virada do dia (o passo 4 do §4.15) ou no levantar, o que vier primeiro. Levantar antes das 8 h
  # interrompe e não conta.
  #
  # O descanso que fechou tira 1 nível de exaustão só se o sobrevivente comeu a ração inteira e bebeu a água inteira
  # "naquele dia": o dia em que ele DEITOU. Se o descanso atravessou uma virada (deitou às 22h, levantou às 7h), a virada
  # já zerou a comida e a água; vale a dose que ela gravou no resultado dela (`dose_inteira`, por sobrevivente). Quem
  # chama passa o minuto de jogo (plano D11).
  module Descanso
    module_function

    # Deitar começa o descanso no minuto de agora; quem já está deitado continua deitado desde antes. No alpendre, quem
    # deita pega a cama livre, e ela fica dele até acordar (`Acampamento.reserva_a_cama!`).
    def deita!(sobrevivente, minuto:)
      return sobrevivente unless sobrevivente.deitado_em.nil?

      sobrevivente.update!(deitado_em: minuto)
      # deitar ao lado de uma fogueira acesa a salva (doc 54 S5a); no fim das 8 h ela já apagou
      Acampamento.salva_no_descanso!(sobrevivente, minuto: minuto)
      Acampamento.reserva_a_cama!(sobrevivente)
    end

    # Levantar: com as 8 h passadas, fecha o descanso (a recuperação do L1.14, o sono zerado, −1 nível com a dose
    # inteira); antes delas, só interrompe. Quem dormiu no frio (FRIA ou pior, L1.13) faz o teste de CON no fim: na falha
    # o descanso não conta (`frio`, RC-07). Devolve o que aconteceu.
    def levanta!(sobrevivente, minuto:, mundo:)
      return { 'fechou' => false, 'interrompido' => false } if sobrevivente.deitado_em.nil?

      unless Necessidades.descanso_fechou?(deitado_em: sobrevivente.deitado_em, minuto: minuto)
        sobrevivente.update!(deitado_em: nil)
        return { 'fechou' => false, 'interrompido' => true }
      end

      frio = Acampamento.frio_no_descanso!(sobrevivente, minuto: minuto, contexto: { 'mundo_id' => mundo&.id })
      unless frio['conta']
        sobrevivente.update!(deitado_em: nil)
        return { 'fechou' => false, 'interrompido' => false, 'frio' => frio }
      end

      dose = dose_do_descanso(sobrevivente, mundo: mundo, minuto: minuto)
      dose = Necessidades.dose_inteira?(comida_g: sobrevivente.comida_g_hoje, agua_ml: sobrevivente.agua_ml_hoje) if dose.nil?
      antes = sobrevivente.exaustao
      fim = Necessidades.descanso(exaustao: antes, dose_inteira: dose)
      sobrevivente.update!(atributos_do_fim(sobrevivente, fim))
      MagiaDaCaca.recarga_do_descanso!(sobrevivente)
      { 'fechou' => true, 'interrompido' => false, 'dose_inteira' => dose, 'exaustao' => fim['exaustao'] - antes,
        'frio' => frio }
    end

    # O que o descanso que fechou grava: a exaustão e o sono da regra pura, e os PV e os dados de vida do contrato com o
    # L1.14 (`Saude.recupera_no_descanso_longo`). O sobrevivente acorda (`deitado_em` nulo).
    def atributos_do_fim(sobrevivente, fim)
      {
        'exaustao' => fim['exaustao'], 'horas_vividas_sem_descanso' => fim['horas'], 'periodos_seguidos' => fim['periodos'],
        'deitado_em' => nil,
      }.merge(Saude.recupera_no_descanso_longo(sobrevivente)).merge(Classe.recarga_do_descanso_longo)
    end

    # A dose do dia em que o descanso começou, quando ele atravessou uma virada JÁ PROCESSADA até `minuto` (nulo: não
    # atravessou, e vale a comida e a água de agora).
    def dose_do_descanso(sobrevivente, mundo:, minuto:)
      return nil if sobrevivente.deitado_em.nil? || mundo.nil?

      virada = Necessidades.proxima_virada(sobrevivente.deitado_em)
      return nil if virada > minuto

      evento = Mundo::Evento.where.not(processado_em: nil).find_by(
        mundo_id: mundo.id, chave: Mundo::Agenda::ViradaDoDia.chave(sobrevivente.vila_id, virada / Necessidades::MINUTOS_NO_DIA),
      )
      evento&.resultado&.dig('sobreviventes', sobrevivente.id.to_s, 'dose_inteira')
    end
  end
end
