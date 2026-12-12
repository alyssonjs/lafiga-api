# frozen_string_literal: true

module Sobreviventes
  # O PATRULHEIRO na caça (doc 52 C5, D12; Livro do Jogador ~7296–7345): a FICHA que rola no lugar do sobrevivente. Aqui só a
  # leitura da ficha (o SAB, o PB, a perícia, os terrenos e inimigos favoritos, as magias que ela conhece) e as regras puras do
  # Explorador Natural e do Inimigo Favorito; o dado é do `RastroNoMundo`/`ColetaNoMundo` e as magias são da `MagiaDaCaca`.
  # Os números (terrenos → zonas do mapa, as 5 magias) moram em `config/mundo/caca.json` (`patrulheiro`).
  module Patrulheiro
    module_function

    # a ficha não é do usuário (nem ele é DM) ou não existe: a mesma mensagem nos dois casos (o controller responde 403)
    class FichaNaoAchada < StandardError; end

    CONFIG = Caca::CONFIG.fetch('patrulheiro').freeze
    TERRENOS = CONFIG.fetch('terrenos').freeze
    MAGIAS = CONFIG.fetch('magias').freeze
    # os nomes da ficha (pt-BR ou do livro em inglês), sem acento e em minúsculas, → o terreno do `caca.json`
    TERRENO_ALIAS = { 'forest' => 'floresta', 'mountain' => 'montanha', 'grassland' => 'pradaria' }.freeze
    INIMIGO_ALIAS = { 'beasts' => 'bestas', 'beast' => 'bestas', 'besta' => 'bestas' }.freeze

    # A ficha do ator: a dele, ou qualquer uma se ele for DM (o precedente do `SaqueDoCombate.vitoria!`).
    def ficha!(ator, sheet_id)
      escopo = Group.user_is_dm?(ator) ? Sheet.all : Sheet.joins(:character).where(characters: { user_id: ator&.id })
      escopo.find_by(id: sheet_id) || raise(FichaNaoAchada, 'ficha não encontrada')
    end

    # (D-lacuna 1) a ficha das MAGIAS da caça é UMA por sobrevivente: a 1ª que conjura fica em `tutorial['ficha_da_caca']` até o
    # descanso longo do jogo (`MagiaDaCaca.recarga_do_descanso!`); outra ficha antes disso → 422 com o nome da amarrada. Cada ficha
    # seria uma reserva a mais de espaços; por isso só a conjura amarra (o rastro, o faro e a coleta só leem a ficha). A ficha
    # amarrada que sumiu (apagada) solta: a nova amarra no lugar.
    #
    # (C6.4) e a ficha é de UM sobrevivente por vez: a mesma ficha (o DM, ou dois logins) amarrada em outro sobrevivente → 422
    # até o descanso longo DAQUELE. O lock da ficha vem antes do do sobrevivente (a ordem fixa evita o impasse entre dois pedidos).
    def amarra!(sobrevivente, sheet)
      sheet.with_lock { amarra_travado!(sobrevivente, sheet) }
    end

    def amarra_travado!(sobrevivente, sheet)
      sobrevivente.with_lock do
        atual = (sobrevivente.tutorial || {})['ficha_da_caca']
        if atual && atual.to_i != sheet.id && (amarrada = Sheet.find_by(id: atual))
          raise Caca::Recusa, "este sobrevivente conjura com a ficha de #{amarrada.character&.name || "nº #{amarrada.id}"}; troca no descanso longo"
        end

        unless atual.to_i == sheet.id
          outro = Sobrevivente.where.not(id: sobrevivente.id).where("tutorial ->> 'ficha_da_caca' = ?", sheet.id.to_s).first
          if outro
            raise Caca::Recusa, "a ficha de #{sheet.character&.name || "nº #{sheet.id}"} já conjura por outro sobrevivente " \
                                "(#{outro.nome.presence || "nº #{outro.id}"}); solta no descanso longo dele"
          end
        end

        sobrevivente.update!(tutorial: (sobrevivente.tutorial || {}).merge('ficha_da_caca' => sheet.id)) unless atual.to_i == sheet.id
      end
      sheet
    end

    # → { 'nivel', 'mod_sab', 'proficiencia', 'sobrevivencia', 'percepcao', 'terrenos', 'zonas', 'bestas', 'cd_magia', ('magias' só com `com_magias: true`: o
    # `KnownSpellsAggregator` é caro e só o `conjura` o usa) }
    def le(sheet, com_magias: false)
      nivel = sheet.current_level.to_i.clamp(1, 20)
      mod_sab = Sobrevivente.modificador(sheet.wis)
      pb = 2 + ((nivel - 1) / 4)
      terrenos = escolhas(sheet, %w[natural_explorer favored_terrain]).map { |t| TERRENO_ALIAS.fetch(t, t) }.uniq
      inimigos = escolhas(sheet, %w[favored_enemy]).map { |i| INIMIGO_ALIAS.fetch(i, i) }
      periciais = pericias(sheet)
      lido = {
        'nivel' => nivel, 'mod_sab' => mod_sab, 'proficiencia' => pb,
        'sobrevivencia' => periciais.any? { |p| p.match?(/sobreviv|survival/) },
        'percepcao' => periciais.any? { |p| p.match?(/percep/) },
        'terrenos' => terrenos & TERRENOS.keys,
        'zonas' => TERRENOS.values_at(*(terrenos & TERRENOS.keys)).flatten.uniq,
        'bestas' => inimigos.include?(CONFIG.fetch('inimigo_das_especies')),
        'cd_magia' => 8 + pb + mod_sab
      }
      lido['magias'] = conhecidas(sheet) if com_magias
      lido
    end

    # a célula do herói está numa zona do terreno favorito (o bônus de proficiência dobra, o dobro de comida, o alerta)
    def no_terreno?(lido, zona)
      lido.present? && zona.present? && lido.fetch('zonas').include?(zona.to_s)
    end

    # vantagem em SAB para ACHAR a criatura marcada (LJ): o Inimigo Favorito (bestas) vale sempre; a Marca do Caçador
    # (`magias_ativas['marca']`, a que está de pé) só no ALVO marcado (`alvo` = o id do bicho) ou nas pegadas do território dele
    # (`especie` + `territorio` [gx, gy]); a outra criatura da mesma espécie não conta
    def vantagem_no_rastro?(lido, magias_ativas, alvo: nil, especie: nil, territorio: nil)
      return false if lido.blank?

      lido.fetch('bestas') || na_marca?(magias_ativas.is_a?(Hash) ? magias_ativas['marca'] : nil, alvo: alvo, especie: especie, territorio: territorio)
    end

    def na_marca?(marca, alvo: nil, especie: nil, territorio: nil)
      return false unless marca.is_a?(Hash)
      return true if alvo.present? && marca['alvo'] == alvo.to_s

      territorio.present? && marca['territorio'].present? && marca['territorio'] == territorio && marca['especie'] == especie.to_s
    end

    # as escolhas (listas) de cada nível da classe: ficha.metadata['class_choices']['per_level'][n][chave], sem acento e em minúsculas
    def escolhas(sheet, chaves)
      por_nivel = sheet.metadata.is_a?(Hash) ? sheet.metadata.dig('class_choices', 'per_level') : nil
      return [] unless por_nivel.is_a?(Hash)

      por_nivel.values.select { |n| n.is_a?(Hash) }.flat_map { |n| chaves.flat_map { |c| Array(n[c]) } }
               .map { |t| normaliza(t) }.reject(&:empty?).uniq
    end

    # a união das perícias da classe, da raça, do antecedente e do mestre, normalizadas
    def pericias(sheet)
      fontes = [sheet.class_summary, sheet.race_summary].map { |r| r.is_a?(Hash) ? r['skills'] : nil }
      fontes << (sheet.metadata.is_a?(Hash) ? sheet.metadata['background_proficiencies'] : nil)
      fontes << sheet.dm_proficiencies if sheet.dm_proficiencies.is_a?(Array)
      fontes.flat_map { |f| Array(f) }.map { |p| normaliza(p) }.uniq
    end

    # as magias da caça (a chave do `caca.json`) que a ficha conhece: a MESMA fonte da ficha (`KnownSpellsAggregator`, que segue
    # `metadata.spell_selections` e ignora as linhas velhas do `SheetKnownSpell`), conhecidas e preparadas de todos os níveis
    def conhecidas(sheet)
      resumo = KnownSpellsAggregator.new(sheet).call
      ids = (resumo[:known_by_level].values + resumo[:prepared_by_level].values).flatten.filter_map { |r| r.is_a?(Hash) ? (r[:id] || r['id']) : nil }.map(&:to_i)
      MAGIAS.select { |_, m| ids.include?(m.fetch('spell_id')) }.keys
    end

    def normaliza(texto)
      I18n.transliterate(texto.to_s).downcase.strip
    end
  end
end
