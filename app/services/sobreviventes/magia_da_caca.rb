# frozen_string_literal: true

module Sobreviventes
  # As MAGIAS DA CAÇA do Patrulheiro (doc 52 C5, D12; Livro do Jogador): Marca do Caçador, Passos sem Pegadas, Amizade Animal,
  # Falar com Animais e Localizar Animais ou Plantas. Quem conjura é a FICHA (`Patrulheiro.le`); o servidor confere que ela
  # conhece a magia e que o círculo vale, valida o alvo (à vista, no alcance) e SÓ DEPOIS gasta o espaço. O espaço é do LIVRO
  # DA CAÇA deste sobrevivente (`gastos`, zera no descanso longo do jogo): a caça NÃO escreve no runtime da ficha da mesa (o
  # jogo é independente, DD-138; a ficha da sessão de mesa não perde espaço por caçar). O total do círculo vem da ficha
  # (`SpellRules.standard_slot_table`); sem espaço, 422.
  #
  # O que se guarda no `tutorial['magias']` do sobrevivente (o jsonb que já existe; sem migration):
  #   { 'concentracao' => { 'magia', 'ate_min' }, 'marca' => { 'alvo', 'especie', 'ate_min' }, 'passos' => { 'ate_min' },
  #     'amizade' => { bicho_id => ate_min }, 'gastos' => { '1' => n, ... } }
  # A concentração é só a da caça (a Marca e os Passos se encerram entre si); não conversa com a do combate.
  module MagiaDaCaca
    module_function

    Recusa = Caca::Recusa
    MAGIAS = Patrulheiro::MAGIAS
    CIRCULO_MAXIMO = 5
    # o que a concentração segura no estado (o descanso longo e a morte apagam)
    CONCENTRACAO = %w[concentracao marca passos].freeze
    # (C6.1, LJ cap. 10) o dano sofrido com a concentração de pé: TR de CON, CD 10 ou metade do dano (o maior)
    CD_MINIMA_DA_CONCENTRACAO = 10
    # → { conjura: { magia:, ... } }. `alvos` (C6.1): os bichos a mais da Amizade num círculo alto (o `alvo` é o primeiro)
    def conjura!(sobrevivente, ficha_lida:, sheet:, magia:, circulo:, col:, lin:, alvo:, especie:, mapa:, minuto:, mundo:, ator: nil, alvos: nil)
      magia = magia.to_s
      regra = MAGIAS[magia] || raise(Recusa, 'magia desconhecida')
      raise Recusa, 'você não conhece essa magia' unless ficha_lida.fetch('magias').include?(magia)

      circulo = Integer(circulo.to_s, exception: false) || raise(Recusa, 'circulo deve ser um inteiro')
      raise Recusa, "circulo deve ir de #{regra.fetch('circulo')} a #{CIRCULO_MAXIMO}" unless circulo.between?(regra.fetch('circulo'), CIRCULO_MAXIMO)

      sobrevivente.with_lock do
        CacaNoMundo.de_pe!(sobrevivente)
        confere_o_espaco!(sobrevivente, sheet, circulo)
        quem = magia == 'amizade' ? ([alvo] + Array(alvos)).map(&:to_s).reject(&:blank?).uniq : alvo.to_s
        efeito, muda = send("efeito_#{magia}", sobrevivente, regra, ficha_lida, circulo, col, lin, quem, especie.to_s, mapa, minuto, mundo)
        grava!(sobrevivente, minuto, muda, regra, magia, circulo)
        { conjura: efeito }
      end
    end

    # o teto: o total do círculo na ficha menos o que ESTE sobrevivente já gastou na caça (`gastos`), não o runtime da ficha
    def confere_o_espaco!(sobrevivente, sheet, circulo)
      LivroDeEspacos.confere!(sobrevivente, sheet, circulo)
    end

    def gastos(sobrevivente)
      LivroDeEspacos.gastos(sobrevivente)
    end

    # o descanso longo do JOGO fechou: volta o espaço da caça, solta a ficha amarrada (outra pode conjurar a partir daqui) e
    # acaba a concentração (LJ: dormir é ficar inconsciente; a Marca e os Passos não passam a noite)
    def recarga_do_descanso!(sobrevivente)
      sobrevivente.with_lock do
        tutorial = (sobrevivente.tutorial || {}).except('ficha_da_caca')
        if tutorial['magias'].is_a?(Hash)
          tutorial = tutorial.merge('magias' => tutorial['magias'].except('gastos', 'extras', 'recibos', LivroDeEspacos::MARCA_ARCANA, *CONCENTRACAO))
        end
        sobrevivente.update!(tutorial: tutorial) if tutorial != sobrevivente.tutorial
      end
    end

    # a morte (e o cair a 0 PV) acaba a concentração: a Marca e os Passos caem; o livro dos espaços e a amizade ficam
    def encerra_a_concentracao!(sobrevivente)
      sobrevivente.with_lock do
        magias = estado(sobrevivente)
        if CONCENTRACAO.any? { |k| magias.key?(k) }
          sobrevivente.update!(tutorial: (sobrevivente.tutorial || {}).merge('magias' => magias.except(*CONCENTRACAO)))
        end
      end
      sobrevivente
    end

    # (C6.1) o dano com a Marca ou os Passos de pé: TR de CON (o corpo do sobrevivente: o modificador dele, a proficiência se a
    # classe dele salva em CON, a exaustão), CD 10 ou metade do dano. Falhou: a concentração acaba (a Amizade e o livro ficam).
    # Chamado pelo `Saude.sofre_dano!` quando o herói fica de pé (cair e morrer já acabam a concentração). → nil sem concentração
    def teste_de_concentracao!(sobrevivente, dano:, minuto:, mundo:)
      e = estado(sobrevivente)
      return nil unless viva(e['marca'], minuto) || viva(e['passos'], minuto)

      cd = [CD_MINIMA_DA_CONCENTRACAO, dano.to_i / 2].max
      dado = Dados::Teste.call(
        chave: "concentracao:sob-#{sobrevivente.id}:min-#{minuto}:pv-#{sobrevivente.pv}:dano-#{dano}",
        atributo: sobrevivente.modificador('con'), proficiencia: sobrevivente.proficiencia,
        proficiente: Array(Classe.da(sobrevivente)&.fetch('salvaguardas', nil)).include?('con'),
        situacional: Saude.penalidade(sobrevivente.exaustao), cd: cd, fonte: :hmac,
        contexto: { 'mundo_id' => mundo&.id, 'sobrevivente_id' => sobrevivente.id, 'causa' => 'concentracao', 'minuto' => minuto }
      )
      manteve = dado.detalhe.fetch('sucesso')
      encerra_a_concentracao!(sobrevivente) unless manteve
      { 'manteve' => manteve, 'total' => dado.total, 'cd' => cd, 'rolagem_id' => dado.id }
    end

    # (C6.1, LJ: "você e os companheiros a até 9 m") os Passos valem para quem conjurou E para quem anda a até `raio_cel` dele, no
    # mesmo mapa (a posição do conjurador é a do último batimento dele)
    def passos_valem?(sobrevivente, minuto, mapa_id:, col:, lin:)
      return true if viva(estado(sobrevivente)['passos'], minuto)

      raio = MAGIAS.fetch('passos').fetch('raio_cel')
      sobrevivente.vila.sobreviventes.where.not(id: sobrevivente.id).any? do |s|
        p = s.posicao
        viva(estado(s)['passos'], minuto) && p.is_a?(Hash) && p['battle_map_id'].to_i == mapa_id.to_i &&
          Caca.distancia(col, lin, p['col'].to_i, p['lin'].to_i) <= raio
      end
    end

    # a Amizade Animal é do grupo: { bicho_id => ate_min } dos mansos ainda de pé em qualquer sobrevivente da vila
    def amizade_do_grupo(vila, minuto)
      vila.sobreviventes.each_with_object({}) do |s, todos|
        (estado(s)['amizade'] || {}).each { |id, ate| todos[id] = [todos[id].to_i, ate.to_i].max if ate.to_i > minuto }
      end
    end

    # MOVER a Marca (LJ: o marcado cai a 0 PV, ação bônus, sem novo espaço): só com a Marca de pé E o marcado caído (abatido, ou
    # sumido DO MAPA DA MARCA: carneado, levado), e o novo alvo vivo, à vista e no alcance (o mesmo `bicho_a_vista!`). Noutro mapa
    # não move: lá o marcado pode estar vivo. Mantém o `ate_min` e a concentração.
    def move_a_marca!(sobrevivente, ficha_lida:, col:, lin:, alvo:, mapa:, minuto:)
      raise Recusa, 'você não conhece essa magia' unless ficha_lida.fetch('magias').include?('marca')

      sobrevivente.with_lock do
        CacaNoMundo.de_pe!(sobrevivente)
        marca = marca_ativa(sobrevivente, minuto) || raise(Recusa, 'não há Marca ativa')
        raise Recusa, 'o marcado está noutro mapa' if marca['mapa_id'] && marca['mapa_id'].to_i != mapa.id

        marcado = todos_os_bichos(mapa).find { |b| b['id'] == marca['alvo'] }
        raise Recusa, 'a Marca ainda está no bicho vivo' if marcado && marcado['estado'] == 'vivo'

        bicho = bicho_a_vista!(mapa, col, lin, alvo.to_s, MAGIAS.fetch('marca').fetch('alcance_cel'), minuto)
        nova = { 'alvo' => bicho['id'], 'especie' => bicho['especie'], 'territorio' => bicho['territorio'], 'mapa_id' => mapa.id,
                 'ate_min' => marca['ate_min'] }.compact
        salva!(sobrevivente, 'marca' => nova)
        { conjura: { magia: 'marca', mover: true, alvo: bicho['id'], especie: bicho['especie'], ate_min: marca['ate_min'] } }
      end
    end

    # as magias de pé agora: { 'marca' => {...}, 'passos' => {...}, 'amizade' => { id => ate_min } } (só o que ainda vale)
    def ativas(sobrevivente, minuto)
      e = estado(sobrevivente)
      { 'marca' => viva(e['marca'], minuto), 'passos' => viva(e['passos'], minuto),
        'amizade' => (e['amizade'].is_a?(Hash) ? e['amizade'].select { |_, ate| ate.to_i > minuto } : {}),
        # o livro do teto: o cliente conta o espaço da caça por ele (os totais da ficha menos isto), não pelo runtime da ficha
        'gastos' => gastos(sobrevivente) }.compact
    end

    def marca_ativa(sobrevivente, minuto)
      viva(estado(sobrevivente)['marca'], minuto)
    end

    # o bicho é amigo deste sobrevivente (a Amizade Animal pegou e ainda dura): não foge, não ataca, não entra no bando
    def manso?(sobrevivente, bicho_id, minuto)
      ate = (estado(sobrevivente)['amizade'] || {})[bicho_id.to_s]
      ate.to_i > minuto
    end

    # a amizade vale para o GRUPO: o bicho é manso se algum sobrevivente da vila é amigo dele
    def manso_no_grupo?(sobrevivente, bicho_id, minuto)
      return true if manso?(sobrevivente, bicho_id, minuto)

      sobrevivente.vila.sobreviventes.where.not(id: sobrevivente.id).any? { |s| manso?(s, bicho_id, minuto) }
    end

    # ferir o manso (atacar, abrir combate contra ele, por qualquer um do grupo) acaba a amizade DELE em todos os sobreviventes da
    # vila; um UPDATE atômico no jsonb (não trava os outros sobreviventes) e o `sobrevivente` em memória é recarregado
    def apaga_a_amizade!(sobrevivente, bicho_id)
      Sobrevivente.where(vila_id: sobrevivente.vila_id).where("tutorial #> '{magias,amizade}' ? :id", id: bicho_id.to_s)
                  .update_all(["tutorial = tutorial #- ARRAY['magias','amizade',?]::text[]", bicho_id.to_s])
      sobrevivente.reload
    end

    def estado(sobrevivente)
      (sobrevivente.tutorial || {}).fetch('magias', nil) || {}
    end

    def viva(magia, minuto)
      magia.is_a?(Hash) && magia['ate_min'].to_i > minuto ? magia : nil
    end

    # ── os efeitos: cada um valida e devolve [a resposta, o que muda no estado]; nada grava antes do espaço ──

    # a Marca dura mais com o espaço alto (LJ: 3º–4º, 8 h; 5º ou mais, 24 h: `dura_min_por_circulo`)
    def efeito_marca(sobrevivente, regra, _ficha, circulo, col, lin, alvo, _especie, mapa, minuto, _mundo)
      bicho = bicho_a_vista!(mapa, col, lin, alvo, regra.fetch('alcance_cel'), minuto)
      dura = regra.fetch('dura_min_por_circulo', {}).fetch(circulo.to_s, regra.fetch('dura_min'))
      ate = minuto + dura
      [{ magia: 'marca', alvo: bicho['id'], especie: bicho['especie'], ate_min: ate },
       { 'marca' => { 'alvo' => bicho['id'], 'especie' => bicho['especie'], 'territorio' => bicho['territorio'], 'mapa_id' => mapa.id,
                      'ate_min' => ate }.compact }]
    end

    def efeito_passos(_sobrevivente, regra, _ficha, _circulo, _col, _lin, _alvo, _especie, _mapa, minuto, _mundo)
      ate = minuto + regra.fetch('dura_min')
      [{ magia: 'passos', furtividade: regra.fetch('furtividade'), sem_rastro: true, ate_min: ate }, { 'passos' => { 'ate_min' => ate } }]
    end

    def efeito_localizar(_sobrevivente, regra, _ficha, _circulo, col, lin, _alvo, especie, mapa, minuto, _mundo)
      Caca.especie(especie)
      semente = mapa.semente.to_i
      perto = todos_os_bichos(mapa)
              .select { |b| b['especie'] == especie && b['estado'] == 'vivo' && PopulacaoDaFauna.a_vista?(b, semente, minuto) &&
                            Caca.distancia(col, lin, b['col'], b['lin']) <= regra.fetch('raio_cel') }
              .min_by { |b| [Caca.distancia(col, lin, b['col'], b['lin']), b['id']] }
      achou = { magia: 'localizar', especie: especie, achou: !perto.nil?, direcao: nil, distancia_cel: nil }
      achou = achou.merge(direcao: RastroNoMundo.direcao(perto['col'] - col, perto['lin'] - lin),
                          distancia_cel: Caca.distancia(col, lin, perto['col'], perto['lin'])) if perto
      [achou, {}]
    end

    def efeito_falar(_sobrevivente, regra, _ficha, _circulo, col, lin, alvo, _especie, mapa, minuto, _mundo)
      bicho = bicho_a_vista!(mapa, col, lin, alvo, regra.fetch('alcance_cel'), minuto)
      semente = mapa.semente.to_i
      vizinhos = todos_os_bichos(mapa).select do |b|
        b['id'] != bicho['id'] && b['estado'] == 'vivo' && PopulacaoDaFauna.a_vista?(b, semente, minuto) &&
          Caca.distancia(bicho['col'], bicho['lin'], b['col'], b['lin']) <= regra.fetch('raio_cel')
      end
      outros = vizinhos.group_by { |b| b['especie'] }.map do |esp, lista|
        mais_perto = lista.min_by { |b| [Caca.distancia(col, lin, b['col'], b['lin']), b['id']] }
        { especie: esp, quantos: lista.size, direcao: RastroNoMundo.direcao(mais_perto['col'] - col, mais_perto['lin'] - lin),
          distancia_cel: Caca.distancia(col, lin, mais_perto['col'], mais_perto['lin']) }
      end.sort_by { |o| [o[:distancia_cel], o[:especie]] }
      [{ magia: 'falar', alvo: bicho['id'], outros: outros }, {}]
    end

    # o bicho rola SAB (a Percepção passiva − 10 como mod: CASA, a ficha da caça não tem SAB) contra a CD da magia.
    # (C6.1, LJ) +1 besta por círculo acima do 1º: `alvos` é a lista (cada bicho à vista, no alcance, neutro); TODOS se conferem
    # antes do 1º dado, e cada um rola o seu
    def efeito_amizade(sobrevivente, regra, ficha, circulo, col, lin, alvos, _especie, mapa, minuto, mundo)
      alvos = Array(alvos)
      raise Recusa, 'escolha o bicho' if alvos.empty?

      maximo = circulo - regra.fetch('circulo') + 1
      raise Recusa, "no #{circulo}º círculo a Amizade pega até #{maximo} #{maximo == 1 ? 'bicho' : 'bichos'}" if alvos.size > maximo

      # (a revisão da C6.1) o bicho já manso do grupo não rola de novo (não gasta o espaço à toa); a recusa diz QUAL bicho
      mansos = sobrevivente.vila ? amizade_do_grupo(sobrevivente.vila, minuto) : {}
      conferidos = alvos.map do |id|
        bicho = bicho_a_vista!(mapa, col, lin, id, regra.fetch('alcance_cel'), minuto)
        raise Recusa, "o #{bicho['especie']} já está manso" if mansos.key?(bicho['id'])
        raise Recusa, "o #{bicho['especie']} não é neutro" unless %w[neutro passivo].include?(PopulacaoDaFauna.humor(bicho, mapa.semente.to_i, minuto)['temperamento'])

        # a chave do d20 é idempotente: repetir no mesmo minuto devolveria a MESMA rolagem e gastaria outro espaço
        chave = "amizade:mapa-#{mapa.id}:#{bicho['id']}:min-#{minuto}:sob-#{sobrevivente.id}"
        raise Recusa, 'o bicho ainda resiste: espere um pouco' if Dados::Rolagem.exists?(chave: chave)

        [bicho, chave]
      end
      ate = minuto + regra.fetch('dura_min')
      resultados = conferidos.map do |bicho, chave|
        mod = Caca.especie(bicho['especie']).fetch('percepcao_passiva', 10) - 10
        dado = Dados::Teste.call(
          chave: chave, atributo: mod, cd: ficha.fetch('cd_magia'),
          fonte: :hmac, contexto: { 'mundo_id' => mundo.id, 'sobrevivente_id' => sobrevivente.id, 'mapa_id' => mapa.id,
                                    'objeto_id' => bicho['id'], 'causa' => 'amizade', 'minuto' => minuto }
        )
        manso = !dado.detalhe.fetch('sucesso')
        { alvo: bicho['id'], especie: bicho['especie'], manso: manso, total: dado.total, cd: ficha.fetch('cd_magia'), rolagem_id: dado.id,
          ate_min: manso ? ate : nil }
      end
      amizade = (estado(sobrevivente)['amizade'] || {}).select { |_, a| a.to_i > minuto }
      amizade = amizade.merge(resultados.select { |r| r[:manso] }.to_h { |r| [r[:alvo], ate] })
      # o 1º bicho segue nos campos de sempre (o cliente antigo lê `alvo`/`manso`); `alvos` traz todos
      [resultados.first.except(:especie).merge(magia: 'amizade', alvos: resultados), { 'amizade' => amizade }]
    end

    # o bicho vivo, à vista e no alcance (422 se não)
    def bicho_a_vista!(mapa, col, lin, alvo, alcance, minuto)
      bicho = todos_os_bichos(mapa).find { |b| b['id'] == alvo }
      raise Recusa, 'o bicho não está aqui' unless bicho
      raise Recusa, 'o bicho já caiu' unless bicho['estado'] == 'vivo'
      raise Recusa, 'o bicho não está à vista' unless PopulacaoDaFauna.a_vista?(bicho, mapa.semente.to_i, minuto)
      raise Recusa, 'longe demais' if Caca.distancia(col, lin, bicho['col'], bicho['lin']) > alcance

      bicho
    end

    def todos_os_bichos(mapa)
      mapa.mapa_blocos.flat_map { |b| b.objetos.select { |o| o['tipo'] == MapaBloco::BICHO } }
    end

    # grava o estado depois do espaço gasto; a Marca e os Passos são concentração: conjurar uma encerra a outra
    def grava!(sobrevivente, minuto, muda, regra, magia, circulo)
      novo = muda.dup
      if regra['concentracao']
        outra = (MAGIAS.select { |_, m| m['concentracao'] }.keys - [magia])
        novo = outra.index_with { |o| nil }.merge(novo).merge('concentracao' => { 'magia' => magia, 'ate_min' => novo.fetch(magia)['ate_min'] })
      end
      novo = novo.merge('gastos' => LivroDeEspacos.gastos_com_mais_um(sobrevivente, circulo))
      salva!(sobrevivente, novo)
    end

    def salva!(sobrevivente, mudancas)
      magias = estado(sobrevivente).merge(mudancas).compact
      sobrevivente.update!(tutorial: (sobrevivente.tutorial || {}).merge('magias' => magias))
    end
  end
end
