# frozen_string_literal: true

class Mundo
  module Agenda
    # Um TESTE CONTRA A MORTE de quem caiu (L1.14, `sobrevivencia.md` §4.8; o PHB cap. 9): o d20 sem atributo, menos a
    # exaustão (RC-15), contra a CD 10, pela fonte `hmac` com a chave do evento. Aplica a regra `Saude.teste_contra_a_morte`
    # e marca o próximo teste (`a_cada` minutos depois), a estabilização (o despertar em 1d4 h), a morte (a volta) ou o
    # acordar com 1 PV.
    #
    # Com `fase` = `desperta`, é o estabilizado que ninguém curou voltando a si com 1 PV.
    #
    # REPROCESSAR dá o mesmo resultado e não grava nada (plano D11): a rolagem guarda o estado de ANTES no contexto, e a
    # conta sai dele e do natural gravado. O evento de uma queda que já acabou (curou, estabilizou, morreu, caiu de novo
    # noutro minuto) não rola: devolve `ignorado`.
    #
    # `dados`: `sobrevivente_id`, `caido_em` (a queda) e `a_cada`; no despertar, `fase`, `estabilizado_em` e `horas`.
    module ContraAMorte
      module_function

      def call(evento, _momento)
        return desperta(evento) if evento.dados['fase'] == 'desperta'

        dados = evento.dados
        chave = "mundo:#{evento.mundo_id}:agenda:#{evento.chave}"
        gravada = Dados::Rolagem.find_by(chave: chave)
        return resultado(dados, gravada.contexto['antes'], gravada.detalhe['natural']) if gravada

        sobrevivente = Sobrevivente.find_by(id: dados['sobrevivente_id'])
        return ignorado(dados) unless valendo?(sobrevivente, dados)

        antes = {
          'sucessos' => sobrevivente.sucessos_contra_a_morte, 'falhas' => sobrevivente.falhas_contra_a_morte,
          'exaustao' => sobrevivente.exaustao,
        }
        rolagem = Dados::Teste.call(
          chave: chave, situacional: Sobreviventes::Saude.penalidade(antes['exaustao']),
          cd: Sobreviventes::Saude::CD_CONTRA_A_MORTE, fonte: :hmac,
          contexto: { 'mundo_id' => evento.mundo_id, 'agenda_id' => evento.id, 'minuto' => evento.minuto,
                      'sobrevivente_id' => sobrevivente.id, 'antes' => antes },
        )
        fim = resultado(dados, antes, rolagem.detalhe['natural'])
        aplica!(sobrevivente, evento, fim)
        fim
      end

      # a queda deste evento ainda corre: caído, sem estabilizar, desde o mesmo minuto
      def valendo?(sobrevivente, dados)
        sobrevivente && Sobreviventes::Saude.caido?(sobrevivente) &&
          !Sobreviventes::Saude.estabilizado?(sobrevivente) && sobrevivente.caido_em == dados['caido_em'].to_i
      end

      def resultado(dados, antes, natural)
        conta = Sobreviventes::Saude.teste_contra_a_morte(
          sucessos: antes['sucessos'].to_i, falhas: antes['falhas'].to_i, exaustao: antes['exaustao'].to_i,
          natural: natural,
        )
        { 'sobrevivente_id' => dados['sobrevivente_id'], 'caido_em' => dados['caido_em'], 'natural' => natural }
          .merge(conta)
      end

      def ignorado(dados)
        { 'sobrevivente_id' => dados['sobrevivente_id'], 'caido_em' => dados['caido_em'], 'ignorado' => true }
      end

      def aplica!(sobrevivente, evento, fim)
        mundo = evento.mundo
        case fim['desfecho']
        when 'segue'
          sobrevivente.update!(sucessos_contra_a_morte: fim['sucessos'], falhas_contra_a_morte: fim['falhas'])
          a_cada = evento.dados['a_cada'].to_i
          a_cada = Sobreviventes::Saude.turno_em_minutos(mundo) unless a_cada.positive?
          Sobreviventes::Saude.marca_o_teste!(sobrevivente, mundo: mundo, minuto: evento.minuto + a_cada)
        when 'estabiliza' then Sobreviventes::Saude.estabiliza!(sobrevivente, minuto: evento.minuto, mundo: mundo)
        when 'morre' then Sobreviventes::Saude.morre_e_marca_a_volta!(sobrevivente, minuto: evento.minuto, mundo: mundo,
                                                                      causa: 'teste_contra_a_morte')
        when 'acorda' then Sobreviventes::Saude.acorda!(sobrevivente, pv: 1)
        end
      end

      # O estabilizado acorda com 1 PV, se ainda está como o evento o deixou (a mesma queda, a mesma estabilização). O
      # resultado só depende dos dados: reprocessar o devolve igual, sem gravar.
      def desperta(evento)
        dados = evento.dados
        sobrevivente = Sobrevivente.find_by(id: dados['sobrevivente_id'])
        if sobrevivente && Sobreviventes::Saude.estabilizado?(sobrevivente) &&
           sobrevivente.caido_em == dados['caido_em'].to_i &&
           sobrevivente.estabilizado_em == dados['estabilizado_em'].to_i
          Sobreviventes::Saude.acorda!(sobrevivente, pv: 1)
        end
        { 'sobrevivente_id' => dados['sobrevivente_id'], 'caido_em' => dados['caido_em'], 'fase' => 'desperta',
          'estabilizado_em' => dados['estabilizado_em'], 'horas' => dados['horas'], 'pv' => 1 }
      end
    end
  end
end
