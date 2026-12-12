# frozen_string_literal: true

module Sobreviventes
  # A PROVA DA ARMA (R6, dia 6 "O caminho e a arma", passo C03): à tarde (14h às 18h de jogo) UM lobo solitário sai na trilha do
  # riacho (junto do 2º marco do R2) para o sobrevivente que tem o passo aberto, 1 contra 1. O servidor é a fonte da verdade e
  # o tique de 5 s do `ProcessoRelogio#pista_rapida` o anda, ao lado da matilha e da onda.
  #
  # - **Quem tem o passo aberto**: online no mapa da vila, de pé, no capítulo `o-caminho`, com o `C02-arma` feito e sem o
  #   `C03-prova`. O lobo nasce `prova: true` e `prova_de: <id do sobrevivente>`; só esse sobrevivente é o alvo dele (os outros
  #   não atraem nem levam mordida), e a matilha da toca o ignora (`Matilha.lobos_do_mapa`). A rota de fuga é a do jogador: o
  #   lobo só persegue dentro do faro (30 células) e, longe de quem o provoca, fica parado; a paliçada e o portão valem.
  # - **O lobo anda** como o da onda (`Defesa.age!`: perseguir, morder, e correr de volta quando cai a ≤ 25% dos PV).
  # - **O fim**: VENCIDA quando o lobo cai (`abatido`) ou foge (some do mapa depois dos 25%); PERDIDA quando o sobrevivente cai
  #   ou morre com o lobo solto; DISPERSA quando a tarde acaba (18h) sem desfecho. Perdida ou dispersa, o lobo volta na tarde
  #   seguinte (outro dia do relógio de jogo). Vencida é para sempre (uma prova por sobrevivente).
  # - `recursos['prova_da_arma'][sobrevivente_id]` → { estado: solta | vencida | perdida | dispersa, dia:, lobo:, solta_em:,
  #   fim_em:, como: abatido | fugiu, col:, lin: }. O `GET …/vila` mostra a de quem pergunta (`para_api`).
  module ProvaDaArma
    module_function

    Recusa = Caca::Recusa
    # a janela da tarde (minutos do dia de jogo): das 14h às 18h
    DE_MIN = 14 * 60
    ATE_MIN = 18 * 60
    # o lobo nasce de 4 a 8 células do 2º marco da trilha
    LONGE = (4..8)
    REGIAO = 16
    CHAVE = 'prova_da_arma'
    PASSO_ARMA = 'C02-arma'
    PASSO_PROVA = 'C03-prova'

    # --- o que o cliente lê ---

    # → o registro da prova deste sobrevivente (ou nil) com a posição do lobo se solto
    def para_api(mapa, sobrevivente)
      reg = mapa&.recursos&.dig(CHAVE, sobrevivente.id.to_s)
      return nil unless reg.is_a?(Hash)

      reg.symbolize_keys
    end

    # o sobrevivente tem o passo da prova aberto? (capítulo `o-caminho`, arma feita, prova por fazer)
    def aberta?(sobrevivente, agora)
      return false unless sobrevivente.classe.present?

      t = Tutorial.para_api(sobrevivente, agora: agora)
      t['roteiro'] == 'o-caminho' && t['feitos'].include?(PASSO_ARMA) && !t['feitos'].include?(PASSO_PROVA)
    end

    # --- o tique ---

    def tique!(agora:)
      ids = BattleMap.where(armazenamento: 'blocos').where("recursos ? 'vila_da_coluna'").pluck(:id)
      ids.sum do |id|
        tique_no_mapa!(BattleMap.find(id), agora: agora).size
      rescue StandardError => e
        Rails.logger.error("[prova_da_arma] o mapa #{id} falhou: #{e.class}: #{e.message}")
        0
      end
    end

    # → os ids dos sobreviventes cuja prova mexeu neste tique
    def tique_no_mapa!(mapa, agora:)
      vila = mapa.servidor&.vila || mapa.group&.vila
      mundo = vila&.mundo
      return [] unless mundo

      minuto = mundo.minuto_em(agora)
      provas = mapa.recursos[CHAVE].is_a?(Hash) ? mapa.recursos[CHAVE] : {}
      soltas = provas.select { |_, r| r['estado'] == 'solta' }.keys
      return [] if soltas.empty? && !(na_tarde?(minuto) && alguem_online?(mapa, vila, agora))

      BattleMap.transaction do
        # a mesma ordem da matilha: o sobrevivente antes do mapa e dos blocos
        vila.sobreviventes.order(:id).lock.load
        mapa.lock!
        mexeu = soltas.select { |sid| anda!(mapa, vila, mundo, vila.sobreviventes.find_by(id: sid), minuto, agora) }
        mexeu + (na_tarde?(minuto) ? solta_para_quem_tem_o_passo!(mapa, vila, minuto, agora) : [])
      end
    end

    def alguem_online?(mapa, vila, agora)
      vila.sobreviventes.where(batimento_em: (agora - Saude::JANELA_ONLINE_S.seconds)..agora)
          .where("posicao ->> 'battle_map_id' = ?", mapa.id.to_s).exists?
    end

    def na_tarde?(minuto)
      (DE_MIN...ATE_MIN).cover?(minuto % Mundo::Relogio::MINUTOS_NO_DIA)
    end

    def dia_de(minuto)
      minuto.div(Mundo::Relogio::MINUTOS_NO_DIA)
    end

    # --- a chegada ---

    def solta_para_quem_tem_o_passo!(mapa, vila, minuto, agora)
      dia = dia_de(minuto)
      online = vila.sobreviventes.where(batimento_em: (agora - Saude::JANELA_ONLINE_S.seconds)..agora)
                   .where("posicao ->> 'battle_map_id' = ?", mapa.id.to_s).order(:id).select { |s| Saude.de_pe?(s) }
      online.filter_map do |s|
        reg = mapa.recursos.dig(CHAVE, s.id.to_s)
        next if reg && (reg['estado'] == 'vencida' || reg['estado'] == 'solta' || reg['dia'] == dia)
        next unless aberta?(s, agora)

        s.id if solta!(mapa, vila, s, minuto, agora)
      end
    end

    # Solta o lobo da prova para `sobrevivente` (o tique da tarde e a rota dev, `ensaio`: ignora a hora). → o registro ou nil
    # sem lugar
    def solta!(mapa, vila, sobrevivente, minuto, agora, ensaio: false)
      centro = mapa.recursos['vila_da_coluna']
      marco = Array(centro&.dig('marcos'))[1] || Array(centro&.dig('marcos')).first
      return nil unless marco

      mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(mapa, marco['col'], marco['lin'], REGIAO))
      blocos = Matilha.blocos_perto(mapa, marco['col'], marco['lin'], REGIAO)
      luz = Matilha.luz_do_mapa(mapa, vila, minuto)
      grades = blocos.to_h { |b| [b, Servidores::Recursos.grades(b)] }
      celulas = blocos.flat_map do |b|
        Servidores::Recursos.celulas(b).filter_map do |c|
          [b, c] if LONGE.cover?(Caca.distancia(c.col, c.lin, marco['col'], marco['lin'])) && !luz.call(c.col, c.lin) &&
                    Servidores::Recursos.livre?(b, grades.fetch(b), c)
        end
      end.sort_by { |_, c| [c.lin, c.col] }
      return nil if celulas.empty?

      dia = dia_de(minuto)
      rng = Random.new(Servidores::Recursos.semente(mapa, "prova-da-arma-#{sobrevivente.id}-#{dia}"))
      bloco, celula = celulas[rng.rand(celulas.size)]
      id = "bicho-prova-#{sobrevivente.id}-#{dia}-#{mapa.id}"
      lobo = CacaNoMundo.novo_bicho('lobo', celula.col, celula.lin).merge('id' => id, 'prova' => true, 'prova_de' => sobrevivente.id)
      CacaNoMundo.grava!(bloco, bloco.objetos + [lobo], nil)
      registro = { 'estado' => 'solta', 'dia' => dia, 'lobo' => id, 'solta_em' => minuto, 'col' => celula.col, 'lin' => celula.lin }
      registro['ensaio'] = true if ensaio
      grava!(mapa, sobrevivente.id, registro)
    end

    # --- o lobo andando ---

    # → true se mexeu (andou, mordeu ou fechou a prova)
    def anda!(mapa, vila, mundo, sobrevivente, minuto, agora)
      return false unless sobrevivente

      reg = mapa.recursos.dig(CHAVE, sobrevivente.id.to_s)
      return false unless reg.is_a?(Hash) && reg['estado'] == 'solta'

      achado = acha_o_lobo(mapa, reg)
      # o lobo sumiu do mapa (outro jogador o espantou até a toca ou a carcaça foi esfolada): o desfecho é o da fuga
      return fecha!(mapa, sobrevivente, reg, nil, 'vencida', minuto, como: 'fugiu') unless achado

      blocos, bloco, lobo = achado
      return fecha!(mapa, sobrevivente, reg, bloco, 'vencida', minuto, como: 'abatido') if lobo['estado'] == 'abatido'
      return fecha!(mapa, sobrevivente, reg, bloco, 'perdida', minuto, lobo: lobo) unless Saude.de_pe?(sobrevivente)
      return fecha!(mapa, sobrevivente, reg, bloco, 'dispersa', minuto, lobo: lobo) unless na_tarde?(minuto) || reg['ensaio']
      # a ≤ 25% dos PV o lobo desiste e sai correndo: já é a vitória (a prova não espera ele chegar à toca)
      return fecha!(mapa, sobrevivente, reg, bloco, 'vencida', minuto, como: 'fugiu', lobo: lobo) if foge?(lobo)

      tique = (agora.to_f / 5).floor
      return false if lobo['tique_em'] == tique

      # só o dono da prova é alvo; longe do faro, o lobo fica parado (a rota de fuga é voltar para a vila)
      alvos = Matilha.alvos_do_mapa(vila, mapa, minuto, agora).select { |s| s.id == sobrevivente.id }
      faro = Matilha::REGRA.fetch('faro_cel')
      return false if alvos.none? { |s| Caca.distancia(lobo['col'], lobo['lin'], s.posicao['col'], s.posicao['lin']) <= faro }

      Defesa.age!(mapa, mapa.recursos.fetch('vila_da_coluna'), blocos, Defesa.campo_dos(blocos), bloco, lobo, [], alvos,
                  Matilha.luz_do_mapa(mapa, vila, minuto), mundo, minuto, agora)
      true
    end

    def foge?(lobo)
      maximo = lobo['pv_max'] || Matilha::REGRA.fetch('pv')
      lobo['pv'] * 100 <= maximo * Matilha::REGRA.fetch('fuga_pv_pct')
    end

    # o lobo da prova nos blocos em volta dele → [blocos, bloco, lobo] ou nil (sumiu: fugiu ao chegar em casa)
    def acha_o_lobo(mapa, reg)
      mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(mapa, reg['col'], reg['lin'], REGIAO))
      pares = Servidores::Recursos.blocos_do_raio(mapa, reg['col'], reg['lin'], REGIAO)
      onde = mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).order(:id).lock.to_a
      bloco = onde.find { |b| b.objetos.any? { |o| o['id'] == reg['lobo'] } }
      return nil unless bloco

      [onde, bloco, bloco.objetos.find { |o| o['id'] == reg['lobo'] }]
    end

    # --- o fim ---

    # Fecha a prova com o `estado` e tira o lobo vivo do mapa (o abatido fica: a carcaça se esfola). → true
    def fecha!(mapa, sobrevivente, reg, bloco, estado, minuto, como: nil, lobo: nil)
      if bloco && lobo && lobo['estado'] == 'vivo'
        CacaNoMundo.grava!(bloco, bloco.objetos.reject { |o| o['id'] == lobo['id'] }, nil)
      end
      extra = { 'estado' => estado, 'fim_em' => minuto }
      extra['como'] = como if como
      grava!(mapa, sobrevivente.id, reg.merge(extra))
      true
    end

    def grava!(mapa, sobrevivente_id, registro)
      provas = (mapa.recursos[CHAVE].is_a?(Hash) ? mapa.recursos[CHAVE] : {}).merge(sobrevivente_id.to_s => registro)
      mapa.update!(recursos: mapa.recursos.merge(CHAVE => provas))
      registro
    end
  end
end
