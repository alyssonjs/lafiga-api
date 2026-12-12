# frozen_string_literal: true

module Sobreviventes
  # AS OFICINAS dos artesãos e o lote diário do ofício (R7, 20/10; `roteiro-dos-dias.md` §13; `trabalhadores-e-oficinas.md`).
  # A vila da coluna é do MAPA (`recursos['vila_da_coluna']`); tudo o que as oficinas guardam mora nela, no `deposito`, e nas
  # peças dos blocos. As regras (os números) estão em `config/mundo/oficinas.json`; o front só mostra.
  #
  # - **As oficinas** são peças que o jogador põe DENTRO da vila com o kit (`Acampamento.coloca!`): a carpintaria (o Tomé), a
  #   forja de pedra (a Ise) e o varal de curtir (o Bruno); uma de cada. O canteiro da horta se cava com a pá (`cava_canteiro!`).
  #   Pôr a primeira arma a agenda do lote (`depois_de_posta!`).
  # - **O depósito** (`vila['deposito']`): os itens que os jogadores deixam (`deposita!`/`retira!`, só dentro da vila), as
  #   encomendas (`encomenda!`: o que cada artesão faz), o lote em curso de cada um e os últimos feitos. O material do lote sai
  #   dele e o produto volta para ele; a comida do artesão também.
  # - **O lote** (a agenda `lote_do_oficio`): às 6h cada artesão `morando`, com cama (a casa dele), a oficina posta e 1 comida no
  #   depósito, passa a `trabalhando` e gasta o material (`comeca!`); 8 h depois (`termina!`) rola d20 + mod + proficiência contra
  #   a CD 12; a margem dá o grau (`graus` do json) e o grau, a porcentagem do que sai. O dado é do servidor (`fonte: :hmac`, a
  #   chave leva o mapa, o artesão e o dia): nada de sorteio no cliente. Se o artesão cai no meio, o material volta ao depósito.
  # - **O Tomé** ergue obras no lugar da encomenda (a casa pequena, a paliçada reforçada e a torre, estas duas só depois da
  #   1ª defesa): o teste precisa de margem >= 0, senão o material volta e o dia seguinte tenta de novo.
  # - **A horta:** a Lia (R8) planta todos os canteiros vazios no lote dela; a colheita sai 3 dias de jogo depois (`colhe!`).
  # - **Os veios de ferro** o servidor põe perto da vila (`semeia_os_veios!`), sem mudar o gerador; a picareta extrai o minério.
  #
  # As travas, sempre nesta ordem: o sobrevivente, o mapa, o bloco.
  module Oficinas
    module_function

    Recusa = Coleta::Recusa
    T = Termica

    CONFIG = JSON.parse(File.read(Rails.root.join('config/mundo/oficinas.json'))).freeze
    LOTE = CONFIG.fetch('lote').freeze
    GRAUS = CONFIG.fetch('graus').freeze
    ARTESAOS = CONFIG.fetch('artesaos').freeze
    LOTES = CONFIG.fetch('lotes').freeze
    OBRAS = CONFIG.fetch('obras').freeze
    HORTA = CONFIG.fetch('horta').freeze
    ARGILA = CONFIG.fetch('argila').freeze
    VEIOS = CONFIG.fetch('veios').freeze
    FEITOS_GUARDADOS = CONFIG.dig('deposito', 'feitos_guardados')
    DIA = Mundo::Relogio::MINUTOS_NO_DIA
    TIPO = 'lote_do_oficio'
    # as oficinas que armam a agenda do lote ao serem postas
    POSTAS_QUE_ARMAM = [T::CARPINTARIA, T::FORJA, T::VARAL, T::CANTEIRO].freeze

    # ───────────────────────────── os graus ─────────────────────────────

    # o grau da margem (total - CD) → { 'grau' =>, 'pct' => }
    def grau_de(margem)
      GRAUS.find { |g| g['margem_ate'].nil? || margem <= g['margem_ate'] }
    end

    # quanto sai de `saem` no grau: a porcentagem arredondada na metade para cima, no mínimo 1 (a falha grande pode dar 0)
    def quantas(saem, grau)
      q = (saem * grau['pct'] + 50).div(100)
      grau['grau'] == 'falha_grande' ? q : [q, 1].max
    end

    # ───────────────────────────── o depósito ─────────────────────────────

    # o depósito da vila como a leitura (cópia funda: quem muda grava de volta inteiro)
    def deposito_de(vila)
      d = vila['deposito'].is_a?(Hash) ? vila['deposito'] : {}
      copia = Marshal.load(Marshal.dump(d))
      { 'itens' => {}, 'encomendas' => {}, 'lotes' => {}, 'feitos' => [], 'parados' => {}, 'n' => 0 }.merge(copia)
    end

    # muda a vila da coluna do mapa sob a trava dele: o bloco recebe a vila de hoje e devolve a nova
    def muda_a_vila!(mapa)
      mapa.with_lock do
        vila = mapa.recursos['vila_da_coluna']
        raise Recusa, 'o grupo ainda não tem a vila da coluna' unless vila.is_a?(Hash)

        novo = yield(vila)
        mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => novo)) unless novo == vila
        novo
      end
    end

    def soma(itens, mais)
      mais.each_with_object(itens.dup) { |(api, n), h| h[api] = h[api].to_i + n }
    end

    def tira(itens, menos)
      menos.each_with_object(itens.dup) do |(api, n), h|
        resto = h[api].to_i - n
        resto.positive? ? h[api] = resto : h.delete(api)
      end
    end

    def cobre?(itens, pede)
      pede.all? { |api, n| itens[api].to_i >= n }
    end

    # A comida do depósito que o artesão come no lote: a de menos gramas (a ração mais barata) primeiro → o api_index ou nil
    def comida_do_deposito(itens)
      apis = itens.select { |_, n| n.to_i.positive? }.keys
      return nil if apis.empty?

      Item.where(api_index: apis).filter_map do |i|
        g = Necessidades.comida_do_item_g(api_index: i.api_index, props: i.props)
        [g, i.api_index] if g.positive?
      end.min&.last
    end

    # { api_index => n } inteiros positivos, ou a recusa
    def quantidades!(itens)
      h = (itens.respond_to?(:to_unsafe_h) ? itens.to_unsafe_h : itens).to_h.to_h { |k, v| [k.to_s, Integer(v.to_s, 10)] }
      raise Recusa, 'diga quais itens e quantos' if h.empty? || h.values.any? { |n| n < 1 }

      h
    rescue ArgumentError, TypeError
      raise Recusa, 'as quantidades são números inteiros'
    end

    # Deixa itens do inventário no depósito (só dentro da vila) → { deposito: { api_index => n } }
    def deposita!(sobrevivente, mapa:, itens:)
      itens = quantidades!(itens)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        dentro_da_vila!(sobrevivente, mapa)
        Inventario.tira!(sobrevivente, itens)
        vila = muda_a_vila!(mapa) { |v| v.merge('deposito' => deposito_de(v).merge('itens' => soma(deposito_de(v)['itens'], itens))) }
        { deposito: vila['deposito']['itens'] }
      end
    end

    # Retira itens do depósito para o inventário (a carga conta) → { deposito: { api_index => n } }
    def retira!(sobrevivente, mapa:, itens:)
      itens = quantidades!(itens)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        dentro_da_vila!(sobrevivente, mapa)
        vila = muda_a_vila!(mapa) do |v|
          dep = deposito_de(v)
          falta = itens.reject { |api, n| dep['itens'][api].to_i >= n }
          raise Recusa, "o depósito não tem #{falta.map { |api, n| "#{n} #{api}" }.join(', ')}" if falta.any?

          v.merge('deposito' => dep.merge('itens' => tira(dep['itens'], itens)))
        end
        ColetaNoMundo.cabe!(sobrevivente, Inventario.peso_g(itens))
        Inventario.adiciona!(sobrevivente, itens)
        { deposito: vila['deposito']['itens'] }
      end
    end

    # A ENCOMENDA: o que o artesão faz nos lotes seguintes. O Tomé ergue uma obra (`produto` + col/lin/rumo do lugar, dentro da
    # vila); a Ise e o Bruno repetem o produto todo dia até a ordem mudar (`produto` vazio cancela). A Lia planta sozinha.
    def encomenda!(sobrevivente, mapa:, npc:, produto: nil, col: nil, lin: nil, rumo: nil, minuto: nil)
      npc = npc.to_s
      raise Recusa, 'esse morador não aceita encomenda' unless ARTESAOS.key?(npc) && npc != 'lia'

      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        dentro_da_vila!(sobrevivente, mapa)
        ordem = produto.present? ? confere_a_ordem!(npc, produto.to_s, mapa, col, lin, rumo) : nil
        vila = muda_a_vila!(mapa) do |v|
          dep = deposito_de(v)
          enc = ordem ? dep['encomendas'].merge(npc => ordem.merge('em' => minuto, 'por' => sobrevivente.id)) : dep['encomendas'].except(npc)
          v.merge('deposito' => dep.merge('encomendas' => enc))
        end
        { encomendas: vila['deposito']['encomendas'] }
      end
    end

    def confere_a_ordem!(npc, produto, mapa, col, lin, rumo)
      if npc == 'tome'
        raise Recusa, 'o Tomé não faz isso' unless OBRAS.key?(produto)
        raise Recusa, 'marque o lugar da obra' unless col.is_a?(Integer) && lin.is_a?(Integer)
        raise Recusa, 'o lugar da obra fica dentro da vila' unless Palicada.na_vila?(mapa, col, lin)
        raise Recusa, 'o rumo é u ou v' if rumo.present? && !MapaBloco::RUMOS_DA_PECA.include?(rumo.to_s)

        { 'produto' => produto, 'col' => col, 'lin' => lin, 'rumo' => rumo.presence&.to_s }.compact
      else
        raise Recusa, 'esse artesão não faz isso' unless LOTES.fetch(npc).any? { |r| r['produto'] == produto }

        { 'produto' => produto }
      end
    end

    # o jogador está dentro do raio da vila (a posição que o servidor conhece)
    def dentro_da_vila!(sobrevivente, mapa)
      p = sobrevivente.posicao
      dentro = p.is_a?(Hash) && p['battle_map_id'].to_i == mapa.id && Palicada.na_vila?(mapa, p['col'].to_i, p['lin'].to_i)
      raise Recusa, 'só dentro da vila' unless dentro
    end

    # ───────────────────────────── as peças da vila ─────────────────────────────

    # [[bloco, objeto]] das peças em volta do centro da vila (as `nomes`, ou todas)
    def pecas_da_vila(mapa, vila, nomes = nil)
      pares = Servidores::Recursos.blocos_do_raio(mapa, vila['col'], vila['lin'], Palicada::RAIO_DA_VILA)
      mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).order(:id).flat_map do |b|
        b.objetos.filter_map { |o| [b, o] if o['tipo'] == MapaBloco::PECA && (nomes.nil? || nomes.include?(o['peca'])) }
      end
    end

    # Pôr uma oficina (ou cavar o canteiro) arma o lote: o próximo `comeca` das 6h
    def depois_de_posta!(mundo, mapa, objeto, minuto:)
      return unless mundo && POSTAS_QUE_ARMAM.include?(objeto['peca'])

      marca!(mundo, mapa, 'comeca', proximo_comeco(minuto))
    end

    # o próximo começo de lote (6h) estritamente depois do minuto
    def proximo_comeco(minuto)
      dia, resto = minuto.divmod(DIA)
      ((resto < LOTE['comeca_min'] ? dia : dia + 1) * DIA) + LOTE['comeca_min']
    end

    def marca!(mundo, mapa, fase, minuto)
      Mundo::Agenda::Marca.call(
        mundo, minuto: minuto, tipo: TIPO, chave: "#{TIPO}:mapa-#{mapa.id}:#{fase}:min-#{minuto}",
        dados: { 'mapa_id' => mapa.id, 'fase' => fase },
      )
    end

    # ───────────────────────────── o lote ─────────────────────────────

    # O handler da agenda → um resumo para o evento
    def roda!(mundo, mapa, fase:, minuto:)
      case fase.to_s
      when 'comeca'
        marca!(mundo, mapa, 'comeca', minuto + DIA)
        marca!(mundo, mapa, 'termina', minuto + LOTE['duracao_min'])
        { 'comecou' => comeca!(mundo, mapa, minuto) }
      when 'termina' then { 'terminou' => termina!(mundo, mapa, minuto) }
      else raise ArgumentError, "fase desconhecida: #{fase.inspect}"
      end
    end

    # Só fora da produção: o lote do dia começa e termina AGORA (sem esperar as 6h nem as 8 h)
    def lote_ja!(mundo, mapa, minuto)
      { comecou: comeca!(mundo, mapa, minuto), terminou: termina!(mundo, mapa, minuto) }
    end

    # Às 6h: quem pode trabalha (consome o material, a comida e as peles) → { 'lotes' => [ids], 'parados' => { id => motivo } }
    def comeca!(mundo, mapa, minuto)
      mapa.with_lock do
        vila = mapa.recursos['vila_da_coluna']
        next({ 'lotes' => [], 'parados' => {} }) unless vila.is_a?(Hash)

        dep = deposito_de(vila)
        pecas = pecas_da_vila(mapa, vila).map(&:last)
        moradores = vila.fetch('moradores', []).dup
        lotes = {}
        parados = {}
        ARTESAOS.each_key do |id|
          i = moradores.index { |m| m['id'] == id }
          next unless i

          plano, motivo = planeja(id, moradores[i], dep, vila, pecas)
          if dep['lotes'].key?(id)
            parados[id] = 'em_lote'
          elsif plano
            dep['itens'] = tira(tira(dep['itens'], plano['entra']), plano['comida'] => 1)
            moradores[i] = moradores[i].merge('estado' => 'trabalhando', 'peles' => moradores[i]['peles'].to_i - plano['peles'].to_i)
            lotes[id] = plano.merge('comeca_em' => minuto, 'termina_em' => minuto + LOTE['duracao_min'])
          else
            parados[id] = motivo
          end
        end
        dep = dep.merge('lotes' => dep['lotes'].merge(lotes), 'parados' => parados)
        mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => vila.merge('moradores' => moradores, 'deposito' => dep)))
        { 'lotes' => lotes.keys, 'parados' => parados }
      end
    end

    # O plano do lote do artesão → [plano, nil] ou [nil, o motivo de não trabalhar]
    def planeja(id, morador, dep, vila, pecas)
      regra = ARTESAOS.fetch(id)
      return [nil, morador['estado']] unless morador['estado'] == 'morando'
      return [nil, 'sem_cama'] if morador['cama'].nil?
      return [nil, 'sem_oficina'] unless pecas.any? { |o| o['peca'] == regra['oficina'] }

      comida = comida_do_deposito(dep['itens'])
      return [nil, 'sem_comida'] unless comida

      plano, motivo = escolhe_o_lote(id, morador, dep, vila, pecas)
      plano ? [plano.merge('comida' => comida), nil] : [nil, motivo]
    end

    # o que o artesão faz hoje: a encomenda, ou o primeiro da lista que o depósito paga
    def escolhe_o_lote(id, morador, dep, vila, pecas)
      enc = dep['encomendas'][id]
      case id
      when 'lia'
        return [nil, 'sem_canteiro'] unless pecas.any? { |o| o['peca'] == T::CANTEIRO && o['estado'] != 'plantado' }

        [{ 'tipo' => 'plantio', 'produto' => HORTA['colheita'], 'entra' => {}, 'peles' => 0 }, nil]
      when 'tome'
        obra = enc && OBRAS[enc['produto']]
        return [nil, 'sem_encomenda'] unless obra
        return [nil, 'antes_da_defesa'] if obra['depois_da_defesa'] && vila['primeira_defesa_em'].blank?
        return [nil, 'sem_material'] unless cobre?(dep['itens'], obra['entra'])

        [{ 'tipo' => 'obra', 'produto' => enc['produto'], 'entra' => obra['entra'], 'peles' => 0,
           'obra' => enc.slice('col', 'lin', 'rumo') }, nil]
      else
        lista = enc ? LOTES.fetch(id).select { |r| r['produto'] == enc['produto'] } : LOTES.fetch(id)
        r = lista.find { |x| cobre?(dep['itens'], x['entra']) && morador['peles'].to_i >= x['peles'].to_i }
        return [nil, 'sem_material'] unless r

        [{ 'tipo' => 'item', 'produto' => r['produto'], 'entra' => r['entra'], 'peles' => r['peles'].to_i, 'saem' => r['saem'] }, nil]
      end
    end

    # Às 14h: cada lote em curso rola e entrega → [os feitos]
    def termina!(mundo, mapa, minuto)
      mapa.with_lock do
        vila = mapa.recursos['vila_da_coluna']
        next([]) unless vila.is_a?(Hash)

        dep = deposito_de(vila)
        moradores = vila.fetch('moradores', []).dup
        feitos = dep['lotes'].keys.sort.map do |id|
          lote = dep['lotes'][id]
          i = moradores.index { |m| m['id'] == id }
          if i.nil? || moradores[i]['estado'] != 'trabalhando'
            interrompe!(dep, moradores, i, id, lote)
          else
            moradores[i] = moradores[i].merge('estado' => 'morando')
            entrega!(mundo, mapa, vila, dep, id, lote, minuto)
          end
        end
        feitos.each_with_index { |f, k| f['n'] = dep['n'] + k + 1 }
        dep = dep.merge('lotes' => {}, 'n' => dep['n'] + feitos.size, 'feitos' => (dep['feitos'] + feitos).last(FEITOS_GUARDADOS))
        mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => vila.merge('moradores' => moradores, 'deposito' => dep)))
        feitos
      end
    end

    # o artesão caiu no meio do lote: o material e as peles voltam (a comida que ele comeu não)
    def interrompe!(dep, moradores, indice, id, lote)
      dep['itens'] = soma(dep['itens'], lote['entra'])
      moradores[indice] = moradores[indice].merge('peles' => moradores[indice]['peles'].to_i + lote['peles'].to_i) if indice
      { 'npc' => id, 'produto' => lote['produto'], 'tipo' => lote['tipo'], 'qtd' => 0, 'interrompido' => true,
        'em' => lote['termina_em'], 'dia' => lote['termina_em'].div(DIA) }
    end

    # O teste e a entrega de um lote → o feito (a linha do roteiro)
    def entrega!(mundo, mapa, vila, dep, id, lote, minuto)
      teste = rola_o_lote(mundo, mapa, id, minuto)
      grau = grau_de(teste['margem'])
      feito = { 'npc' => id, 'produto' => lote['produto'], 'tipo' => lote['tipo'], 'qtd' => 0, 'grau' => grau['grau'],
                'natural' => teste['natural'], 'total' => teste['total'], 'cd' => teste['cd'], 'em' => minuto,
                'dia' => minuto.div(DIA) }
      feito['obra_prima'] = true if teste['natural'] == 20 && lote['tipo'] == 'item'
      case lote['tipo']
      when 'item'
        feito['qtd'] = quantas(lote['saem'], grau)
        dep['itens'] = soma(dep['itens'], lote['produto'] => feito['qtd']) if feito['qtd'].positive?
      when 'plantio' then feito.merge!(planta!(mapa, vila, grau, minuto))
      when 'obra' then feito.merge!(ergue!(mapa, dep, lote, teste, minuto))
      end
      feito
    end

    # d20 + mod + proficiência contra a CD; uma chave por mapa, artesão e dia (o mesmo pedido rola o mesmo dado)
    def rola_o_lote(mundo, mapa, id, minuto)
      regra = ARTESAOS.fetch(id)
      dia = minuto.div(DIA)
      d20 = Dados::Teste.call(
        chave: "oficio:mapa-#{mapa.id}:#{id}:dia-#{dia}", atributo: regra.fetch('mod'), proficiencia: LOTE.fetch('proficiencia'),
        proficiente: true, cd: LOTE.fetch('cd'), fonte: :hmac,
        contexto: { 'mundo_id' => mundo.id, 'mapa_id' => mapa.id, 'npc' => id, 'causa' => 'lote_do_oficio', 'minuto' => minuto },
      )
      { 'natural' => d20.detalhe['natural'], 'total' => d20.total, 'cd' => LOTE.fetch('cd'), 'margem' => d20.detalhe['margem'],
        'rolagem_id' => d20.id }
    end

    # A obra do Tomé: margem >= 0 e o lugar livre → a peça entra; senão o material volta ao depósito e a encomenda fica
    def ergue!(mapa, dep, lote, teste, minuto)
      obra = OBRAS.fetch(lote['produto'])
      motivo = if teste['margem'].negative? then 'teste'
               else
                 begin
                   lugar = lote.fetch('obra')
                   Acampamento.monta_a_peca!(mapa, lugar['col'], lugar['lin'], lote['produto'], minuto, 0, nil, rumo: lugar['rumo'])
                   nil
                 rescue Coleta::Recusa => e
                   e.message
                 end
               end
      if motivo
        dep['itens'] = soma(dep['itens'], lote['entra'])
        return { 'obra' => { 'ok' => false, 'motivo' => motivo } }
      end
      dep['encomendas'] = dep['encomendas'].except('tome')
      { 'qtd' => 1, 'obra' => { 'ok' => true, 'peca' => lote['produto'], 'evento' => obra['evento'] }.merge(lote['obra'].slice('col', 'lin')) }
    end

    # ───────────────────────────── a horta ─────────────────────────────

    # CAVA um canteiro com a pá (DD-186): dentro da vila, a até `raio_da_agua` células de água, em chão de grama/terra/lavrada, no
    # máximo 4 → { canteiro:, bloco: }
    def cava_canteiro!(sobrevivente, mapa:, col:, lin:, minuto:, mundo:, ator: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        raise Recusa, HORTA['recusa_ferramenta'] unless Inventario.quantidades(sobrevivente)[HORTA['ferramenta']].to_i.positive?
        raise Recusa, 'o canteiro fica dentro da vila' unless Palicada.na_vila?(mapa, col, lin)

        vila = mapa.recursos['vila_da_coluna']
        raise Recusa, "a vila já tem os #{HORTA['maximo']} canteiros" if pecas_da_vila(mapa, vila, [T::CANTEIRO]).size >= HORTA['maximo']

        bloco = mapa.mapa_blocos.find_by(bc: col.div(MapaBloco::LADO), bl: lin.div(MapaBloco::LADO))
        raise Recusa, 'fora do mapa' unless bloco&.tem_a_celula?(col, lin)
        raise Recusa, 'aqui não se cava' unless HORTA['chao'].include?(bloco.chao_da_celula(col, lin).to_s)
        raise Recusa, HORTA['recusa_longe_da_agua'] unless agua_perto?(mapa, col, lin, HORTA['raio_da_agua'])

        feito = Acampamento.monta_a_peca!(mapa, col, lin, T::CANTEIRO, minuto, sobrevivente.id, ator,
                                          extra: { 'individuo' => 1 + ((col * 7 + lin * 13) % 4) })
        depois_de_posta!(mundo, mapa, feito[:peca], minuto: minuto)
        { canteiro: feito[:peca], bloco: feito[:bloco] }
      end
    end

    # há água (rio, riacho, lagoa) a até `raio` células?
    def agua_perto?(mapa, col, lin, raio)
      blocos = {}
      (-raio..raio).any? do |dl|
        (-raio..raio).any? do |dc|
          c = col + dc
          l = lin + dl
          next false if c.negative? || l.negative?

          chave = [c.div(MapaBloco::LADO), l.div(MapaBloco::LADO)]
          bloco = blocos.fetch(chave) { blocos[chave] = mapa.mapa_blocos.find_by(bc: chave[0], bl: chave[1]) }
          bloco&.tem_a_celula?(c, l) && Coleta.fonte_de_agua?(bloco.na_grade('agua', c, l))
        end
      end
    end

    # O plantio do lote da Lia: todo canteiro vazio vira `plantado`, e a colheita sai em `colhe_min`. A falha grande não planta.
    # → { 'qtd' => canteiros plantados, 'rende' => espigas por canteiro }
    def planta!(mapa, vila, grau, minuto)
      rende = (HORTA['rende_base'] * grau['pct'] + 50).div(100)
      return { 'qtd' => 0, 'rende' => 0 } if grau['grau'] == 'falha_grande'

      rende = [rende, 1].max
      plantados = 0
      pecas_da_vila(mapa, vila, [T::CANTEIRO]).each do |bloco, canteiro|
        next if canteiro['estado'] == 'plantado'

        bloco = MapaBloco.lock.find(bloco.id)
        novo = canteiro.merge('estado' => 'plantado', 'plantado_em' => minuto, 'colhe_em' => minuto + HORTA['colhe_min'], 'rende' => rende)
        Acampamento.grava!(bloco, Acampamento.troca(bloco.objetos, novo), nil)
        plantados += 1
      end
      { 'qtd' => plantados, 'rende' => rende }
    end

    # COLHE o canteiro maduro da célula → { colheu: { col, lin, ganhou: { espiga-de-trigo => n } }, bloco: }
    def colhe!(sobrevivente, mapa:, col:, lin:, minuto:, ator: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        bloco = MapaBloco.lock.find_by(battle_map_id: mapa.id, bc: col.div(MapaBloco::LADO), bl: lin.div(MapaBloco::LADO))
        canteiro = bloco&.objetos&.find { |o| o['peca'] == T::CANTEIRO && o['col'] == col && o['lin'] == lin }
        raise Recusa, 'não há canteiro nesta célula' unless canteiro
        raise Recusa, 'o canteiro não está plantado' unless canteiro['estado'] == 'plantado'
        raise Recusa, "ainda não está maduro (colhe no minuto #{canteiro['colhe_em']})" if minuto < canteiro['colhe_em'].to_i

        ganha = { HORTA.fetch('colheita') => canteiro['rende'].to_i }
        ColetaNoMundo.cabe!(sobrevivente, Inventario.peso_g(ganha))
        Inventario.adiciona!(sobrevivente, ganha)
        vazio = canteiro.except('plantado_em', 'colhe_em', 'rende').merge('estado' => 'vazio')
        Acampamento.grava!(bloco, Acampamento.troca(bloco.objetos, vazio), ator)
        { colheu: { col: col, lin: lin, ganhou: ganha }, bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
      end
    end

    # ───────────────────────────── os veios de ferro ─────────────────────────────

    # O servidor põe `quantos` veios numa coroa em volta da vila, determinístico pela semente do mapa (como a vila da coluna e
    # o moinho: NÃO muda o gerador). Espera os blocos do raio estarem semeados; idempotente. → 0 (nenhum coletável entra)
    def semeia_os_veios!(mapa, ator: nil)
      vila = mapa.recursos['vila_da_coluna']
      return 0 unless vila.is_a?(Hash) && mapa.recursos['veios_de_ferro'].nil? && !mapa.recursos['veios_sem_lugar']

      pares = Servidores::Recursos.blocos_do_raio(mapa, vila['col'], vila['lin'], VEIOS['ate'] + 2)
      quadro = { bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq }
      return 0 unless mapa.mapa_blocos.where(quadro).where.not(recursos_versao: nil).count == pares.size

      blocos = mapa.mapa_blocos.lock.where(quadro).to_a
      livres = Servidores::Recursos.vila_celulas_livres(mapa, blocos)
      achados = escolhe_os_veios(mapa, vila, livres)
      return mapa.update!(recursos: mapa.recursos.merge('veios_sem_lugar' => true)) && 0 if achados.empty?

      grava_os_veios!(mapa, blocos, achados, ator)
      0
    end

    # as células 2×2 livres da coroa, embaralhadas pela semente, com 10 células entre os veios → [[col, lin, individuo]]
    def escolhe_os_veios(mapa, vila, livres)
      rng = Random.new(Servidores::Recursos.semente(mapa, 'veios-de-ferro-v1'))
      cx = vila['col']
      cy = vila['lin']
      ate = VEIOS['ate']
      livre = ->(c, l) { c.between?(0, mapa.width - 1) && l.between?(0, mapa.height - 1) && livres.include?(l * mapa.width + c) }
      candidatos = (-ate..ate).step(2).flat_map do |dx|
        (-ate..ate).step(2).filter_map do |dy|
          d = Math.hypot(dx, dy)
          [cx + dx, cy + dy] if d >= VEIOS['de'] && d <= ate
        end
      end
      lado = MapaBloco::LADO
      achados = []
      candidatos.shuffle(random: rng).each do |c, l|
        break if achados.size == VEIOS['quantos']
        next unless c.div(lado) == (c + 1).div(lado) && (l - 1).div(lado) == l.div(lado)
        next unless [[c, l], [c + 1, l], [c, l - 1], [c + 1, l - 1]].all? { |cc, ll| livre.call(cc, ll) }
        next if achados.any? { |ac, al, _| Math.hypot(ac - c, al - l) < 10 }

        achados << [c, l, 1 + rng.rand(4)]
      end
      achados
    end

    def grava_os_veios!(mapa, blocos, achados, ator)
      por_bloco = Hash.new { |h, k| h[k] = [] }
      achados.each do |c, l, individuo|
        por_bloco[[c.div(MapaBloco::LADO), l.div(MapaBloco::LADO)]] << {
          'id' => "peca-#{T::VEIO}-#{c}-#{l}", 'tipo' => MapaBloco::PECA, 'peca' => T::VEIO, 'col' => c, 'lin' => l,
          'posta_em' => 0, 'posta_por' => 0, 'colunas' => 2, 'linhas' => 2, 'individuo' => individuo,
          'estoque' => VEIOS['estoque'], 'estoque_max' => VEIOS['estoque']
        }
      end
      por_bloco.each do |(bc, bl), novos|
        Servidores::Recursos.grava!(blocos.find { |b| b.bc == bc && b.bl == bl }, novos, ator)
      end
      guardados = achados.map { |c, l, _| { 'id' => "peca-#{T::VEIO}-#{c}-#{l}", 'col' => c, 'lin' => l } }
      mapa.update!(recursos: mapa.recursos.merge('veios_de_ferro' => guardados))
    end

    # EXTRAI o minério do veio (a picareta no inventário, como a pedra): um teste FOR + Atletismo decide o rendimento; o veio
    # perde o que saiu e esgota em 0. → { extraiu: { id, ganhou, estoque, teste }, bloco: }
    def extrai_minerio!(sobrevivente, mapa:, bc:, bl:, objeto_id:, minuto:, mundo:, ator: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        raise Recusa, VEIOS['recusa_ferramenta'] unless Inventario.quantidades(sobrevivente)[VEIOS['ferramenta']].to_i.positive?

        bloco = MapaBloco.lock.find_by(battle_map_id: mapa.id, bc: bc, bl: bl)
        veio = bloco&.objetos&.find { |o| o['id'] == objeto_id.to_s && o['peca'] == T::VEIO }
        raise Recusa, 'não há veio de ferro aqui' unless veio
        raise Recusa, 'o veio está esgotado' unless veio['estoque'].to_i.positive?

        teste = ColetaNoMundo.rola_a_extracao(sobrevivente, mapa, minuto, mundo, VEIOS['ferramenta'],
                                              chave: "veio:mapa-#{mapa.id}:#{veio['id']}", contexto: { 'objeto_id' => veio['id'] })
        minimo, maximo = VEIOS['rende']
        qtd = [teste['sucesso'] ? maximo : minimo, veio['estoque'].to_i].min
        ganha = { VEIOS['minerio'] => qtd }
        ColetaNoMundo.cabe!(sobrevivente, Inventario.peso_g(ganha))
        Inventario.adiciona!(sobrevivente, ganha)
        novo = veio.merge('estoque' => veio['estoque'].to_i - qtd)
        Acampamento.grava!(bloco, Acampamento.troca(bloco.objetos, novo), ator)
        { extraiu: { id: veio['id'], ganhou: ganha, estoque: novo['estoque'], teste: teste },
          bloco: { bc: bloco.bc, bl: bloco.bl, versao: bloco.versao } }
      end
    end

    # ───────────────────────────── a leitura ─────────────────────────────

    # O que o `GET …/vila/oficinas` mostra: o depósito, os artesãos (com o motivo de não trabalhar), as oficinas postas, os
    # canteiros e os veios → nil sem a vila da coluna
    def para_api(mapa, minuto:)
      vila = mapa&.recursos&.dig('vila_da_coluna')
      return nil unless vila.is_a?(Hash)

      dep = deposito_de(vila)
      pecas = pecas_da_vila(mapa, vila).map(&:last)
      veios = mapa.mapa_blocos.flat_map { |b| b.objetos.select { |o| o['peca'] == T::VEIO } }
      {
        deposito: dep.slice('itens', 'encomendas', 'lotes', 'feitos', 'parados', 'n'),
        artesaos: ARTESAOS.to_h do |id, regra|
          m = vila.fetch('moradores', []).find { |x| x['id'] == id }
          [id, { oficina: regra['oficina'], mod: regra['mod'], morador: !m.nil?, estado: m && m['estado'], cama: m && !m['cama'].nil?,
                 peles: m && m['peles'].to_i, tem_oficina: pecas.any? { |o| o['peca'] == regra['oficina'] } }]
        end,
        oficinas: pecas.select { |o| [T::CARPINTARIA, T::FORJA, T::VARAL].include?(o['peca']) }
                       .map { |o| o.slice('id', 'peca', 'col', 'lin', 'rumo', 'colunas', 'linhas') },
        canteiros: pecas.select { |o| o['peca'] == T::CANTEIRO }.map { |o| o.slice('id', 'col', 'lin', 'estado', 'colhe_em', 'rende', 'individuo') },
        veios: veios.map { |o| o.slice('id', 'col', 'lin', 'estoque', 'estoque_max', 'individuo') },
        lote: { comeca_min: LOTE['comeca_min'], duracao_min: LOTE['duracao_min'], cd: LOTE['cd'], proximo_comeco_em: proximo_comeco(minuto) },
        depois_da_defesa: vila['primeira_defesa_em'].present?
      }
    end

    def de_pe!(sobrevivente)
      raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)
    end
  end
end
