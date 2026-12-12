# frozen_string_literal: true

class Mundo
  module Agenda
    # A VIRADA DO DIA (L1.11; `sobrevivencia.md` §4.15, §5 e §7): às 4h, para cada sobrevivente vivo da vila, em ordem de
    # id, na ordem do §4.15 (`Sobreviventes::Necessidades.vira`): 1. a comida; 2. a água; 3. o sono; 4. o descanso que
    # fechou; 5. a morte por exaustão 6. O 6. (o retorno) é do L1.14: a morte marca a volta na agenda.
    #
    # - **O offline nunca cobra (RC-11, DD-11):** só leva exaustão quem está online (o último batimento cabe na janela
    #   `Necessidades::ONLINE_S` antes da hora real da virada) e fora da proteção de quem acabou de voltar. Os outros: a
    #   fome anda até o limite e para; a sede e o sono não contam; o descanso de quem deitou fecha mesmo assim.
    # - **A hora real** vem do `momento[:agora]`, que o `Avanca` passa (a hora em que o mundo processa o evento). Sem
    #   ela, ninguém está online e nada cobra.
    # - **Os dados:** `Dados::Teste` com a fonte `hmac` e uma chave por sobrevivente e por dia: reprocessar rola o mesmo.
    # - **O feed:** a vila não tem `schedule` (o `session_feed_items` pede uma), então o que a virada fez fica no
    #   `resultado` do evento, por sobrevivente; o HUD e o resumo da manhã leem dali.
    #
    # Uma chave por vila e por dia; no fim, marca a próxima. `dados`: `vila_id`. Com a semente, marca também o clima do
    # dia seguinte (L1.9, `Clima.garante!`) e o põe no `resultado`.
    module ViradaDoDia
      module_function

      TIPO = 'virada_do_dia'

      def chave(vila_id, dia)
        "#{TIPO}:vila-#{vila_id}:dia-#{dia}"
      end

      # A próxima virada (4h) depois de `minuto`; idempotente pela chave.
      def marca_a_proxima(mundo, vila, minuto)
        proxima = Sobreviventes::Necessidades.proxima_virada(minuto)
        Marca.call(mundo, minuto: proxima, tipo: TIPO, chave: chave(vila.id, proxima / Relogio::MINUTOS_NO_DIA),
                          dados: { 'vila_id' => vila.id })
      end

      def call(evento, momento)
        vila = Vila.find_by(id: evento.dados['vila_id'])
        return { 'vila_id' => evento.dados['vila_id'], 'ignorado' => true } unless vila

        # o clima de hoje e de amanhã pela semente (L1.9), antes das travas dos sobreviventes (a vila primeiro, como no clima)
        clima = Mundo::Agenda::Clima.garante!(evento.mundo, vila, evento.minuto)
        agora_ms = momento[:agora] && Relogio.ms(momento[:agora])
        anteriores = ja_viraram(evento, vila, momento[:dia])
        resultados = vila.sobreviventes.order(:id).lock.reject { |s| morto?(s) }.to_h do |s|
          [s.id.to_s, vira!(s, evento, momento, agora_ms, primeira: !anteriores.include?(s.id.to_s))]
        end
        marca_a_proxima(evento.mundo, vila, evento.minuto)
        { 'vila_id' => vila.id, 'dia' => momento[:dia], 'hora' => momento[:hora], 'sobreviventes' => resultados }
          .merge(clima ? { 'clima' => clima.map { |d| d.slice('dia', 'primeira_noite', 'episodios') } } : {})
      end

      # Os sobreviventes que a virada de ontem já contou (a primeira virada de cada um não soma as horas do sono).
      def ja_viraram(evento, vila, dia)
        ontem = Evento.find_by(mundo_id: evento.mundo_id, chave: chave(vila.id, dia - 1))
        (ontem&.resultado || {}).fetch('sobreviventes', {}).keys
      end

      def vira!(sobrevivente, evento, momento, agora_ms, primeira:)
        cobra = cobra?(sobrevivente, agora_ms)
        antes = sobrevivente.exaustao
        e, frio = frio_no_descanso(sobrevivente, evento)
        conta = Sobreviventes::Necessidades.vira(
          e, cobra: cobra, primeira: primeira, minuto: evento.minuto, rola: rola(sobrevivente, momento[:dia], evento),
        )
        grava!(sobrevivente, conta, evento)
        resultado = {
          'cobra' => cobra, 'primeira' => primeira, 'exaustao_antes' => antes, 'exaustao' => conta['estado']['exaustao'],
          'passos' => conta['passos'], 'dose_inteira' => conta['dose_inteira'], 'descansou' => conta['descansou'],
          'morreu' => conta['morre'], 'deitado_em' => e['deitado_em'],
        }.merge(frio ? { 'frio_no_descanso' => frio } : {})
        telemetria_da_virada(sobrevivente, evento, resultado, e)
        resultado
      end

      def telemetria_da_virada(sobrevivente, evento, resultado, estado)
        agua = resultado['passos'].find { |p| p['passo'] == 'agua' }
        teste = agua && agua['teste']
        if teste && teste['sucesso'] == false
          Sobreviventes::Telemetria.grava_do_servidor!(sobrevivente, 'tut_falha',
            minuto: evento.minuto, causa: 'sede', natural: teste['natural'], total: teste['total'], cd: teste['cd'])
        end
        frio = resultado['frio_no_descanso']
        if frio && frio['teste'] && !frio['teste']['sucesso']
          teste = frio['teste']
          Sobreviventes::Telemetria.grava_do_servidor!(sobrevivente, 'tut_falha',
            minuto: evento.minuto, causa: 'frio_no_descanso', natural: teste['natural'], total: teste['total'], cd: teste['cd'])
        end
        return unless resultado['primeira']

        inicio = (evento.minuto.div(Relogio::MINUTOS_NO_DIA) - 1) * Relogio::MINUTOS_NO_DIA + 1080
        horas = evento.mundo.eventos.where(tipo: 'hora_gelada', minuto: inicio...evento.minuto)
                      .where.not(processado_em: nil).count do |e|
          e.resultado&.dig('sobreviventes', sobrevivente.id.to_s, 'cobra') == true
        end
        Sobreviventes::Telemetria.grava_do_servidor!(sobrevivente, 'tut_manha',
          minuto: evento.minuto, vivo: !resultado['morreu'], exaustao: resultado['exaustao'],
          agua_ml: estado['agua_ml'], comida_g: estado['comida_g'], descansou: resultado['descansou'],
          horas_geladas: horas, minutos_ate_fogo: Sobreviventes::Telemetria.minutos_ate_fogo(sobrevivente))
      rescue StandardError => e
        # a telemetria nunca derruba a virada
        Rails.logger.warn("[telemetria] virada: #{e.class}: #{e.message}")
      end

      # O descanso que fecha nesta virada passa antes pelo frio (L1.13): quem dormiu em FRIA ou pior faz CON CD 10, e na
      # falha o descanso não conta (o `deitado_em` sai antes da conta pura, que então não o fecha). → [estado, frio]
      def frio_no_descanso(sobrevivente, evento)
        e = estado(sobrevivente, evento)
        return [e, nil] unless Sobreviventes::Necessidades.descanso_fechou?(deitado_em: e['deitado_em'], minuto: evento.minuto)

        frio = Sobreviventes::Acampamento.frio_no_descanso!(
          sobrevivente, minuto: evento.minuto, contexto: { 'mundo_id' => evento.mundo_id, 'agenda_id' => evento.id },
        )
        [frio['conta'] ? e : e.merge('deitado_em' => nil), frio]
      end

      def estado(sobrevivente, evento)
        {
          'con' => sobrevivente.atributos['con'], 'exaustao' => sobrevivente.exaustao,
          'meios_dias' => sobrevivente.meios_dias_sem_comer, 'comida_g' => sobrevivente.comida_g_hoje,
          'agua_ml' => sobrevivente.agua_ml_hoje, 'horas' => sobrevivente.horas_vividas_sem_descanso,
          'periodos' => sobrevivente.periodos_seguidos, 'deitado_em' => sobrevivente.deitado_em,
          'dose_do_descanso' => Sobreviventes::Descanso.dose_do_descanso(sobrevivente, mundo: evento.mundo,
                                                                                       minuto: evento.minuto),
        }
      end

      def grava!(sobrevivente, conta, evento)
        novo = conta['estado']
        atributos = {
          'exaustao' => novo['exaustao'], 'meios_dias_sem_comer' => novo['meios_dias'], 'comida_g_hoje' => 0,
          'agua_ml_hoje' => 0, 'horas_vividas_sem_descanso' => novo['horas'], 'periodos_seguidos' => novo['periodos'],
          'deitado_em' => novo['deitado_em'],
        }
        if conta['descansou']
          atributos.merge!(Sobreviventes::Saude.recupera_no_descanso_longo(sobrevivente))
          atributos.merge!(Sobreviventes::Classe.recarga_do_descanso_longo)
        end
        sobrevivente.update!(atributos)
        Sobreviventes::MagiaDaCaca.recarga_do_descanso!(sobrevivente) if conta['descansou']
        morre!(sobrevivente, minuto: evento.minuto, mundo: evento.mundo) if conta['morre']
      end

      # O teste da virada: a CON do sobrevivente, o −2 por nível de exaustão, a chave do dia.
      def rola(sobrevivente, dia, evento)
        lambda do |tipo, cd:, exaustao:|
          rolagem = Dados::Teste.call(
            chave: "#{TIPO}:#{tipo}:sob-#{sobrevivente.id}:dia-#{dia}",
            atributo: sobrevivente.modificador('con'),
            situacional: Sobreviventes::Necessidades.penalidade_d20(exaustao),
            cd: cd, fonte: :hmac,
            contexto: { 'mundo_id' => evento.mundo_id, 'agenda_id' => evento.id, 'sobrevivente_id' => sobrevivente.id,
                        'causa' => tipo, 'minuto' => evento.minuto },
          )
          { 'sucesso' => rolagem.detalhe['sucesso'], 'natural' => rolagem.detalhe['natural'], 'total' => rolagem.total,
            'cd' => cd, 'rolagem_id' => rolagem.id, 'chave' => rolagem.chave }
        end
      end

      # ───────── o que a hora gelada também usa ─────────

      # Online e fora da proteção, na hora real dada (nula: ninguém está online).
      def cobra?(sobrevivente, agora_ms)
        return false if agora_ms.nil?

        Sobreviventes::Necessidades.cobra?(
          batimento_ms: sobrevivente.batimento_em && Relogio.ms(sobrevivente.batimento_em),
          protegido_ms: sobrevivente.protegido_ate && Relogio.ms(sobrevivente.protegido_ate),
          agora_ms: agora_ms,
        )
      end

      # O morto não vira (o critério do L1.14: o `morto_em` fica depois da volta enquanto o corpo tiver itens).
      def morto?(sobrevivente)
        Sobreviventes::Saude.morto?(sobrevivente)
      end

      # A exaustão 6 mata (§4.2): a morte inteira do L1.14 (o `morre!`, o corpo e a volta marcada na agenda).
      def morre!(sobrevivente, minuto:, mundo:)
        Sobreviventes::Saude.morre_e_marca_a_volta!(sobrevivente, minuto: minuto, mundo: mundo)
      end
    end
  end
end
