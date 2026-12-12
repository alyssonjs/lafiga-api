# frozen_string_literal: true

module Servidores
  # OS ANDARILHOS (R8, dia 10 do roteiro; `roteiro-dos-dias.md` §14): dois viajantes aparecem na trilha, um evento do mapa
  # determinístico pelo servidor. Quando o jogador fala com eles ("acolher"), os dois seguem sozinhos para a vila (a regra do
  # roteiro: nada de escolta, "vejo vocês lá") e chegam 90 min de jogo depois: um vira o **guarda** (a ronda, `Vigilia`) e o outro
  # o **companheiro** (`Sobreviventes::Companheiro`). Os dois entram na lista dos moradores (`recursos['vila_da_coluna']
  # ['moradores']`, ids `guarda` e `companheiro`, ofícios `guarda` e `companheiro`, sem casa) no estado `a_caminho` → `morando`.
  #
  # - **Quando aparecem** (`convocados?`): a vila tem a TORRE (`torre_da_palicada`, a peça do R7) ou, enquanto a torre não
  #   existe, a paliçada está FECHADA e o grupo está no dia 10 ou depois (`DIA_DO_GRUPO`; o dia do grupo conta do dia da chegada
  #   da vila, `vila.dia_da_chegada`, o da primeira noite = dia 1). Aparecem uma vez (`recursos['andarilhos']`), de dia, e esperam na trilha.
  # - **Onde**: junto do 2º marco do R2 (a trilha do riacho); duas células livres a ≤ 4 do marco, escolhidas por ordem de
  #   distância e de linha/coluna (determinístico, sem sorteio).
  # - **`recursos['andarilhos']`** → { estado: na_trilha | acolhidos, visto_em:, acolhidos_em:, por:, gente: [{ id, nome,
  #   oficio, col, lin }] }.
  module Andarilhos
    module_function

    Recusa = Sobreviventes::Coleta::Recusa

    CHAVE = 'andarilhos'
    TORRE = 'torre_da_palicada'
    DIA_DO_GRUPO = 10
    ALCANCE = 3
    # o marco da trilha onde eles esperam (o 2º, índice 1)
    MARCO = 1
    GENTE = [
      { 'id' => 'guarda', 'nome' => 'Dara', 'oficio' => 'guarda' },
      { 'id' => 'companheiro', 'nome' => 'Fidel', 'oficio' => 'companheiro' }
    ].freeze
    # a hora do dia em que eles podem aparecer: de dia (6h às 18h)
    DE_DIA = (360...1080)

    # o registro dos andarilhos do mapa (ou nil) como o cliente lê
    def para_api(mapa)
      reg = mapa&.recursos&.dig(CHAVE)
      return nil unless reg.is_a?(Hash)

      { estado: reg['estado'], visto_em: reg['visto_em'], acolhidos_em: reg['acolhidos_em'], por: reg['por'],
        gente: reg.fetch('gente', []).map { |g| g.symbolize_keys.slice(:id, :nome, :oficio, :col, :lin) } }
    end

    # o evento do mapa: se já é a hora e ainda não vieram, põe os dois na trilha → true se apareceram agora; com a trava do
    # chamador. `forcar: true` (o gancho de dev) ignora a hora e a condição.
    def chama!(mapa, minuto:, forcar: false)
      return false if mapa.recursos[CHAVE].present? || !mapa.recursos['vila_da_coluna'].is_a?(Hash)
      return false unless forcar || (DE_DIA.cover?(minuto % Mundo::Relogio::MINUTOS_NO_DIA) && convocados?(mapa, minuto))

      gente = onde_esperam(mapa)
      return false unless gente

      mapa.update!(recursos: mapa.recursos.merge(CHAVE => { 'estado' => 'na_trilha', 'visto_em' => minuto, 'gente' => gente }))
      true
    end

    # a condição do evento: a torre existe, ou (sem torre) a paliçada fechada e o dia 10 do grupo
    def convocados?(mapa, minuto)
      return true if tem_torre?(mapa)

      Sobreviventes::Defesa.vila_fechada?(mapa) && dia_do_grupo(mapa, minuto).to_i >= DIA_DO_GRUPO
    end

    def tem_torre?(mapa)
      vila = mapa.recursos['vila_da_coluna']
      pares = Recursos.blocos_do_raio(mapa, vila['col'], vila['lin'], Sobreviventes::Palicada::RAIO_DA_VILA)
      mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq)
          .where('objetos @> ?::jsonb', [{ peca: TORRE }].to_json).exists?
    end

    # o dia do grupo: 1 no dia da chegada da vila (`dia_da_chegada`, o da primeira noite); nil antes dela
    def dia_do_grupo(mapa, minuto)
      vila = mapa.servidor&.vila || mapa.group&.vila
      chegada = vila&.dia_da_chegada
      chegada && (Mundo::Clima.dia_do_clima(minuto) - chegada + 1)
    end

    # o jogador acolhe os dois (a ≤ ALCANCE de qualquer um): viram `a_caminho` e chegam em 90 min → { andarilhos:, ja_estava: }
    def acolhe!(mapa, sobrevivente, minuto:)
      sobrevivente.with_lock do
        raise Recusa, 'o sobrevivente não está de pé' unless Sobreviventes::Saude.de_pe?(sobrevivente)

        mapa.with_lock do
          reg = mapa.recursos[CHAVE]
          raise Moradores::NaoEncontrado, 'Not found' unless reg.is_a?(Hash)
          next({ andarilhos: para_api(mapa), ja_estava: true }) if reg['estado'] == 'acolhidos'

          p = sobrevivente.posicao
          perto = p.is_a?(Hash) && p['battle_map_id'].to_i == mapa.id && reg['gente'].any? do |g|
            Sobreviventes::Caca.distancia(p['col'].to_i, p['lin'].to_i, g['col'], g['lin']) <= ALCANCE
          end
          raise Recusa, 'longe demais dos andarilhos' unless perto

          vila = mapa.recursos['vila_da_coluna']
          chegam = minuto + Moradores::CAMINHO_DOS_ANDARILHOS_MIN
          novos = reg['gente'].map do |g|
            g.slice('id', 'nome', 'oficio').merge('estado' => 'a_caminho', 'casa' => nil, 'cama' => nil, 'chega_em' => chegam)
          end
          moradores = vila.fetch('moradores', []).reject { |m| novos.any? { |n| n['id'] == m['id'] } } + novos
          andarilhos = reg.merge('estado' => 'acolhidos', 'acolhidos_em' => minuto, 'por' => sobrevivente.id)
          mapa.update!(recursos: mapa.recursos.merge(CHAVE => andarilhos, 'vila_da_coluna' => vila.merge('moradores' => moradores)))
          { andarilhos: para_api(mapa), ja_estava: false }
        end
      end
    end

    # --- internos ---

    # as duas células de espera: as livres mais perto do 2º marco, a ≤ 4 dele (cada uma a pelo menos 1 do marco), por distância
    def onde_esperam(mapa)
      vila = mapa.recursos['vila_da_coluna']
      marco = vila.fetch('marcos', [])[MARCO] || vila.fetch('marcos', []).last
      return nil unless marco

      pares = Recursos.blocos_do_raio(mapa, marco['col'], marco['lin'], 6)
      quadro = { bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq }
      blocos = mapa.mapa_blocos.where(quadro).to_a
      livres = Recursos.vila_celulas_livres(mapa, blocos)
      candidatas = (-4..4).flat_map { |dy| (-4..4).map { |dx| [marco['col'] + dx, marco['lin'] + dy] } }
                          .select { |c, l| (c != marco['col'] || l != marco['lin']) && livres.include?(l * mapa.width + c) }
                          .sort_by { |c, l| [Math.hypot(c - marco['col'] - 1, l - marco['lin'] - 1), l, c] }
      return nil if candidatas.size < GENTE.size

      GENTE.each_with_index.map { |g, i| g.merge('col' => candidatas[i][0], 'lin' => candidatas[i][1]) }
    end
  end
end
