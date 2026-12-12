# frozen_string_literal: true

class Mundo
  module Agenda
    # A HORA GELADA (L1.11; `sobrevivencia.md` §4.5; o DMG; RC-16): a cada hora de jogo na faixa GELADA, CON CD 10 ou +1
    # exaustão, para quem está online e fora da proteção (o offline nunca cobra, RC-11). A resistência a frio da raça dá
    # vantagem no teste, não o passe. A exaustão 6 mata.
    #
    # DOIS MODOS:
    # - **pela térmica** (L1.13, o normal): `dados` só com `vila_id`. A faixa de cada um sai de
    #   `Sobreviventes::Acampamento.faixa_de` (a base de `argoba.yml` × a hora, a fogueira, o abrigo, a cama, o molhado,
    #   o vento); antes, o molhado seca ao fogo ou no abrigo. No fim, se alguém foi cobrado (online), marca a hora cheia
    #   seguinte (`marca_a_proxima`); o batimento e a posição também a marcam, idempotentes pela chave.
    # - **a faixa explícita** (L1.11, os testes e quem já souber a faixa): `dados` com `faixa` (a base da vila) e, se
    #   houver, `faixas` (`sobrevivente_id` → faixa); só o molhado −1 entra. Não marca a hora seguinte.
    module HoraGelada
      module_function

      TIPO = 'hora_gelada'

      def chave(vila_id, minuto)
        "#{TIPO}:vila-#{vila_id}:min-#{minuto}"
      end

      def marca(mundo, vila, minuto:, faixa:, faixas: {})
        Sobreviventes::Necessidades.faixa(faixa)
        Marca.call(mundo, minuto: minuto, tipo: TIPO, chave: chave(vila.id, minuto),
                          dados: { 'vila_id' => vila.id, 'faixa' => faixa.to_s, 'faixas' => faixas.transform_keys(&:to_s) })
      end

      # a hora cheia seguinte, pela térmica (idempotente pela chave)
      def marca_a_proxima(mundo, vila, minuto)
        proxima = ((minuto / 60) + 1) * 60
        Marca.call(mundo, minuto: proxima, tipo: TIPO, chave: chave(vila.id, proxima), dados: { 'vila_id' => vila.id })
      end

      def call(evento, momento)
        vila = Vila.find_by(id: evento.dados['vila_id'])
        return { 'vila_id' => evento.dados['vila_id'], 'ignorado' => true } unless vila

        explicita = evento.dados.key?('faixa')
        agora_ms = momento[:agora] && Relogio.ms(momento[:agora])
        resultados = vila.sobreviventes.order(:id).lock.reject { |s| ViradaDoDia.morto?(s) }.to_h do |s|
          [s.id.to_s, explicita ? hora!(s, evento, agora_ms) : hora_pela_termica!(s, vila, evento, agora_ms)]
        end
        marca_a_proxima(evento.mundo, vila, evento.minuto) if !explicita && resultados.values.any? { |r| r['cobra'] }
        { 'vila_id' => vila.id, 'dia' => momento[:dia], 'hora' => momento[:hora], 'sobreviventes' => resultados }
      end

      def hora!(sobrevivente, evento, agora_ms)
        n = Sobreviventes::Necessidades
        base = (evento.dados['faixas'] || {})[sobrevivente.id.to_s] || evento.dados['faixa']
        molhado = n.molhado?(molhado_ate: sobrevivente.molhado_ate, minuto: evento.minuto)
        cobra!(sobrevivente, evento, n.faixa_do_sobrevivente(base: base, molhado: molhado), agora_ms, 'molhado' => molhado)
      end

      def hora_pela_termica!(sobrevivente, vila, evento, agora_ms)
        conta = Sobreviventes::Acampamento.seca!(sobrevivente, vila: vila, minuto: evento.minuto)
        cobra!(sobrevivente, evento, conta['faixa'], agora_ms,
               'molhado' => conta['molhado'], 'base' => conta['base'], 'partes' => conta['partes'])
      end

      def cobra!(sobrevivente, evento, faixa, agora_ms, extra)
        n = Sobreviventes::Necessidades
        cobra = ViradaDoDia.cobra?(sobrevivente, agora_ms)
        teste = n.frio(faixa: faixa, cobra: cobra)['pede'] ? rola(sobrevivente, evento) : nil
        frio = n.frio(faixa: faixa, cobra: cobra, sucesso: teste && teste['sucesso'])
        antes = sobrevivente.exaustao
        depois = n.prende_exaustao(antes + frio['exaustao'])
        sobrevivente.update!(exaustao: depois) if depois != antes
        morreu = depois >= n::EXAUSTAO_MAXIMA
        Sobreviventes::Saude.morre_e_marca_a_volta!(sobrevivente, minuto: evento.minuto, mundo: evento.mundo,
                                                    causa: 'frio') if morreu
        if frio['pede']
          onde = extra['molhado'] ? 'molhado' : (extra.dig('partes', 'fogueira').to_i != 0 ? 'na luz' : 'longe')
          Sobreviventes::Telemetria.grava_do_servidor!(sobrevivente, 'tut_gelada',
                                                        minuto: evento.minuto, exaustao_depois: depois, onde: onde)
          if teste && !teste['sucesso']
            Sobreviventes::Telemetria.grava_do_servidor!(sobrevivente, 'tut_falha',
                                                          minuto: evento.minuto, causa: 'frio',
                                                          natural: teste['natural'], total: teste['total'], cd: teste['cd'])
          end
        end
        { 'cobra' => cobra, 'faixa' => faixa }.merge(extra).merge(
          'teste' => teste, 'exaustao_antes' => antes, 'exaustao' => depois, 'morreu' => morreu,
        )
      end

      def rola(sobrevivente, evento)
        n = Sobreviventes::Necessidades
        rolagem = Dados::Teste.call(
          chave: "#{TIPO}:frio:sob-#{sobrevivente.id}:min-#{evento.minuto}",
          atributo: sobrevivente.modificador('con'),
          situacional: n.penalidade_d20(sobrevivente.exaustao),
          vantagem: n.vantagem_contra_o_frio(sobrevivente.tracos['resistencias']),
          cd: n::CD_FRIO, fonte: :hmac,
          contexto: { 'mundo_id' => evento.mundo_id, 'agenda_id' => evento.id, 'sobrevivente_id' => sobrevivente.id,
                      'causa' => 'frio', 'minuto' => evento.minuto },
        )
        { 'sucesso' => rolagem.detalhe['sucesso'], 'natural' => rolagem.detalhe['natural'], 'total' => rolagem.total,
          'vantagem' => rolagem.detalhe['vantagem'], 'cd' => n::CD_FRIO, 'rolagem_id' => rolagem.id,
          'chave' => rolagem.chave }
      end
    end
  end
end
