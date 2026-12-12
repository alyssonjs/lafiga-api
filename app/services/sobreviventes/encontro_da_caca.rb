# frozen_string_literal: true

module Sobreviventes
  # O ENCONTRO da caça (doc 52 §7.2 e §9.4, a C3): a luta por turnos roda no cliente; o servidor abre o encontro (trava o bicho e o
  # bando para um sobrevivente, e dá o alarme aos da mesma espécie) e o fecha (confere o desfecho dentro da plausibilidade e grava).
  # O que vai no bicho do bloco (sem migration): `encontro: { id, sob, desde, pv0, col0, lin0 }`, `alerta_ate` (o alarme, em minutos
  # do mundo) e `sangue: [{ col, lin, minuto }]`. O encontro vale 15 min reais; o expirado é como se não existisse.
  module EncontroDaCaca
    module_function

    Recusa = Caca::Recusa
    VALIDADE_S = 15 * 60
    ALCANCE_CEL = 12
    BANDO_CEL = 6
    FUGA_MINIMA_CEL = 12
    FECHA_APOS_S = 2
    ALARME_MIN = 30
    SANGUE_MAXIMO = 40
    SANGUE_A_CADA = 2
    DESFECHOS = %w[abatido fugiu ficou].freeze

    LUTA_MAXIMA_BYTES = 12 * 1024
    ID_DO_MW5 = /\A[A-Za-z0-9_-]{1,40}\z/

    # (doc 54 S5c) o aparelho antigo, depois que outro retomou a luta (409)
    class Conflito < StandardError; end

    # o encontro vivo do bicho (nil = livre ou expirado); o pulso (`renova!`) empurra o prazo pelo `renovado`
    def vivo(bicho, agora)
      e = bicho['encontro']
      return nil unless e.is_a?(Hash) && e['desde'].present?

      ate = expira_em(e)
      ate && agora < ate ? e : nil
    end

    def expira_em(encontro)
      base = Time.zone.parse((encontro['renovado'] || encontro['desde']).to_s)
      base && base + VALIDADE_S
    end

    def travado?(bicho, agora)
      !vivo(bicho, agora).nil?
    end

    # o sobrevivente tem um encontro de caça VIVO em algum mapa da vila dele? (doc 54 S5a: não se salva a fogueira no
    # meio da luta, nem a de outro mapa)
    def em_combate?(sobrevivente, agora)
      MapaBloco.where(battle_map_id: sobrevivente.vila.mapas_em_blocos.select(:id))
               .where('objetos @> ?', [{ 'encontro' => { 'sob' => sobrevivente.id } }].to_json).any? do |b|
        b.objetos.any? { |o| o.dig('encontro', 'sob') == sobrevivente.id && travado?(o, agora) }
      end
    end

    # (doc 54 S5c) O PULSO: a cada turno e a cada ~20 s o cliente renova a trava e guarda o PV do herói, a célula dele e o estado da
    # luta (≤ 12 KB) no próprio encontro. A `sessao` sobe a cada retomada: o aparelho com a menor leva 409 e para.
    # → { encontro: { id:, expira_em:, sessao: } }
    def renova!(sobrevivente, mapa:, encontro_id:, sessao:, pv_do_heroi:, luta:, col:, lin:, agora:, ator: nil, mw5: nil)
      sobrevivente.with_lock do
        raise Recusa, 'sessao deve ser um inteiro a partir de 1' unless sessao.is_a?(Integer) && sessao >= 1
        raise Recusa, 'pv_do_heroi deve ser um inteiro a partir de 0' unless pv_do_heroi.is_a?(Integer) && pv_do_heroi >= 0
        raise Recusa, 'col e lin devem ser inteiros' unless col.is_a?(Integer) && lin.is_a?(Integer)
        raise Recusa, 'luta deve ser um objeto' unless luta.is_a?(Hash)
        raise Recusa, 'a luta passa de 12 KB' if luta.to_json.bytesize > LUTA_MAXIMA_BYTES
        # (C6.2f, E1) o id do combate compartilhado (MW5) que continua esta luta: curto e sem símbolos (o servidor só o devolve na `volta`)
        raise Recusa, 'mw5 inválido' unless mw5.nil? || (mw5.is_a?(String) && ID_DO_MW5.match?(mw5))

        blocos = mapa.mapa_blocos.where('objetos @> ?', [{ 'encontro' => { 'id' => encontro_id.to_s } }].to_json).order(:id).lock.to_a
        do_encontro = blocos.flat_map { |b| b.objetos.select { |o| o.dig('encontro', 'id') == encontro_id.to_s }.map { |o| [b, o] } }
        raise Recusa, 'o encontro não existe ou já fechou' if do_encontro.empty?

        dono = do_encontro.first.last['encontro']
        raise Recusa, 'o encontro é de outro sobrevivente' unless dono['sob'] == sobrevivente.id
        raise Recusa, 'o encontro expirou' unless vivo(do_encontro.first.last, agora)
        raise Conflito, 'a luta continuou em outro aparelho' if sessao < dono['sessao'].to_i

        lider = do_encontro.map(&:last).find { |o| o['encontro'].key?('luta') }&.fetch('id') || do_encontro.first.last['id']
        pulso = { 'renovado' => agora.iso8601, 'sessao' => sessao, 'pv_heroi' => pv_do_heroi }
        blocos.each do |bloco|
          objetos = bloco.objetos.map do |o|
            next o unless o.dig('encontro', 'id') == encontro_id.to_s

            e = o['encontro'].merge(pulso)
            e = e.merge('luta' => luta, 'heroi' => { 'col' => col, 'lin' => lin }) if o['id'] == lider
            e = e.merge('mw5' => mw5) if o['id'] == lider && mw5
            o.merge('encontro' => e)
          end
          CacaNoMundo.grava!(bloco, objetos, ator)
        end
        { encontro: { id: encontro_id.to_s, expira_em: (agora + VALIDADE_S).iso8601, sessao: sessao } }
      end
    end

    # (doc 54 S5c) A VOLTA, lida na carga do mundo: o encontro VIVO do sobrevivente volta com a luta salva (o cliente o retoma);
    # o VENCIDO aplica o último PV do pulso, destrava os bichos onde estavam e diz `terminou` (o herói volta à fogueira).
    # → { volta: { estado: 'viva' | 'terminou' | 'nenhum', ... } }
    def volta!(sobrevivente, minuto:, agora:, mundo:, ator: nil)
      sobrevivente.with_lock do
        blocos = MapaBloco.where(battle_map_id: sobrevivente.vila.mapas_em_blocos.select(:id))
                          .where('objetos @> ?', [{ 'encontro' => { 'sob' => sobrevivente.id } }].to_json).order(:id).lock.to_a
        meus = blocos.flat_map { |b| b.objetos.select { |o| o.dig('encontro', 'sob') == sobrevivente.id }.map { |o| [b, o] } }
        viva = meus.find { |_, o| vivo(o, agora) }
        if viva
          id = viva.last.dig('encontro', 'id')
          do_encontro = meus.select { |_, o| o.dig('encontro', 'id') == id }
          lider = do_encontro.map(&:last).find { |o| o['encontro'].key?('luta') } || do_encontro.first.last
          e = lider['encontro']
          mapa = viva.first.battle_map
          sessao = nova_sessao!(blocos, id, ator)
          r = resposta(e, do_encontro.map(&:last), mapa.semente.to_i, minuto)
          return { volta: { estado: 'viva', battle_map_id: mapa.id, alvo_id: lider['id'], sessao: sessao,
                            heroi: e['heroi'], luta: e['luta'], mw5: e['mw5'] }.merge(r) }
        end
        return { volta: { estado: 'nenhum' } } if meus.empty?

        pv = meus.map { |_, o| o.dig('encontro', 'pv_heroi') }.compact.min
        solta_os_vencidos!(blocos, sobrevivente.id, ator)
        { volta: { estado: 'terminou', sobrevivente: { pv: pv.is_a?(Integer) ? cai_no_heroi!(sobrevivente, pv, minuto, mundo) : sobrevivente.pv } } }
      end
    end

    # (doc 54 S5c, Fable #5) quem retoma (a `volta` ou o reataque do mesmo bicho) ganha a sessão seguinte JÁ no servidor, sob a
    # trava: o aparelho antigo leva 409 no próximo pulso ou desfecho, mesmo que o novo ainda não tenha pulsado
    def nova_sessao!(blocos, encontro_id, ator)
      atual = blocos.flat_map(&:objetos).select { |o| o.dig('encontro', 'id') == encontro_id }.map { |o| o.dig('encontro', 'sessao').to_i }.max.to_i
      nova = [atual, 1].max + 1
      blocos.each do |bloco|
        objetos = bloco.objetos.map do |o|
          o.dig('encontro', 'id') == encontro_id ? o.merge('encontro' => o['encontro'].merge('sessao' => nova)) : o
        end
        CacaNoMundo.grava!(bloco, objetos, ator) unless objetos == bloco.objetos
      end
      nova
    end

    # os encontros vencidos do sobrevivente saem dos bichos (eles ficam onde a luta os deixou no servidor: a célula de origem)
    def solta_os_vencidos!(blocos, sob, ator)
      blocos.each do |bloco|
        objetos = bloco.objetos.map { |o| o.dig('encontro', 'sob') == sob ? o.except('encontro') : o }
        CacaNoMundo.grava!(bloco, objetos, ator) unless objetos == bloco.objetos
      end
    end

    def alarme_cel(regra)
      regra['alarme_cel'] || (2 * regra['alerta_cel'].to_i)
    end

    # → { encontro: { id:, expira_em:, bichos: [...] } }
    def abre!(sobrevivente, mapa:, bc:, bl:, objeto_id:, col:, lin:, minuto:, agora:, ator: nil, mundo: nil)
      alheios = [] # [[dono, pv]] dos donos de luta vencida que não são quem abre: caem DEPOIS do commit (Fable 2ª #6)
      sobrevivente.with_lock do
        CacaNoMundo.de_pe!(sobrevivente)
        semente = mapa.semente.to_i
        blocos, _origem, alvo = trava_o_alvo!(mapa, bc, bl, objeto_id)
        raise Recusa, 'o bicho já caiu' unless alvo['estado'] == 'vivo'
        raise Recusa, 'o bicho não está à vista' unless PopulacaoDaFauna.a_vista?(alvo, semente, minuto)
        raise Recusa, 'longe demais' if Caca.distancia(col, lin, alvo['col'], alvo['lin']) > ALCANCE_CEL

        # (doc 52 C5) abrir combate contra o manso acaba a amizade em todo o grupo (e o manso de qualquer membro não entra no bando do encontro)
        MagiaDaCaca.apaga_a_amizade!(sobrevivente, alvo['id'])
        dele = vivo(alvo, agora)
        if dele
          raise Recusa, 'o bicho já está em combate' unless dele['sob'] == sobrevivente.id

          # (doc 54 S5c, Fable #2) o reataque do bicho da própria luta viva é uma RETOMADA: a sessão nova e a luta salva
          sessao = nova_sessao!(blocos, dele['id'], ator)
          bichos_dele = blocos.flat_map { |b| b.objetos.select { |o| o.dig('encontro', 'id') == dele['id'] } }
          lider = bichos_dele.find { |o| o['encontro'].key?('luta') }
          r = resposta(dele, bichos_dele, semente, minuto)
          return { encontro: r[:encontro].merge(sessao: sessao, luta: lider&.dig('encontro', 'luta'), heroi: lider&.dig('encontro', 'heroi')) }
        end

        regra = Caca.especie(alvo['especie'])
        todos = blocos.flat_map { |b| b.objetos.select { |o| o['tipo'] == MapaBloco::BICHO && o['especie'] == alvo['especie'] && o['estado'] == 'vivo' } }
        livres = todos.reject { |o| travado?(o, agora) }
        bando = livres.select { |o| o['id'] != alvo['id'] && !MagiaDaCaca.manso_no_grupo?(sobrevivente, o['id'], minuto) && Caca.distancia(alvo['col'], alvo['lin'], o['col'], o['lin']) <= BANDO_CEL &&
                                   PopulacaoDaFauna.a_vista?(o, semente, minuto) }
                      .sort_by { |o| [Caca.distancia(alvo['col'], alvo['lin'], o['col'], o['lin']), o['id']] }
        no_encontro = [alvo] + bando
        ids = no_encontro.map { |o| o['id'] }
        alarme = alarme_cel(regra)
        alarmados = livres.select { |o| !ids.include?(o['id']) && Caca.distancia(alvo['col'], alvo['lin'], o['col'], o['lin']) <= alarme }.map { |o| o['id'] }

        acerta_os_vencidos!(no_encontro, sobrevivente, minuto, mundo, alheios)
        marca = { 'id' => SecureRandom.hex(6), 'sob' => sobrevivente.id, 'desde' => agora.iso8601,
                  'pv0' => nil, 'col0' => nil, 'lin0' => nil }
        blocos.each do |bloco|
          mudou = false
          objetos = bloco.objetos.map do |o|
            if ids.include?(o['id'])
              mudou = true
              o.merge('encontro' => marca.merge('pv0' => o['pv'], 'col0' => o['col'], 'lin0' => o['lin']))
            elsif alarmados.include?(o['id'])
              mudou = true
              o.merge('alerta_ate' => minuto + ALARME_MIN)
            else o
            end
          end
          CacaNoMundo.grava!(bloco, objetos, ator) if mudou
        end
        gravados = blocos.flat_map { |b| b.objetos.select { |o| ids.include?(o['id']) } }
        resposta(marca, gravados.sort_by { |o| ids.index(o['id']) }, semente, minuto)
      end.tap { cai_nos_donos_alheios!(alheios, minuto, mundo) }
    end

    # (doc 54 S5c, Fable #4) o bicho de uma luta VENCIDA vai a um encontro novo: antes de sobrescrever, o último PV do pulso cai
    # no dono (a `volta` dele já não acharia o encontro). Quem abre cai na hora (já está trancado); o dono ALHEIO só entra na
    # lista `alheios` e cai depois do commit, FORA do lock de quem abre (`cai_nos_donos_alheios!`): a ordem sobrevivente → blocos
    # da conjura/desfecho nunca se inverte, sem deadlock (Fable C6.2f #9, 2ª revisão #6).
    def acerta_os_vencidos!(bichos, sobrevivente, minuto, mundo, alheios)
      vencidos = bichos.map { |o| o['encontro'] }.select { |e| e.is_a?(Hash) && e['pv_heroi'].is_a?(Integer) }
      vencidos.group_by { |e| e['sob'] }.each do |sob, es|
        pv = es.map { |e| e['pv_heroi'] }.min
        if sob == sobrevivente.id
          cai_no_heroi!(sobrevivente, pv, minuto, mundo) unless Saude.morto?(sobrevivente)
        else
          alheios << [sob, pv]
        end
      end
    end

    # depois do commit: o PV do pulso cai no dono alheio, com o lock só dele
    def cai_nos_donos_alheios!(alheios, minuto, mundo)
      alheios.each do |sob, pv|
        dono = Sobrevivente.find_by(id: sob)
        next if !dono || Saude.morto?(dono)

        dono.with_lock { cai_no_heroi!(dono, pv, minuto, mundo) }
      end
    end

    # → { bichos: [...], sobrevivente: { pv: } }
    def fecha!(sobrevivente, mapa:, encontro_id:, bichos:, rodadas:, pv_do_heroi:, minuto:, agora:, mundo:, ator: nil, sessao: 0)
      sobrevivente.with_lock do
        CacaNoMundo.de_pe!(sobrevivente)
        raise Recusa, 'rodadas deve ser um inteiro a partir de 1' unless rodadas.is_a?(Integer) && rodadas >= 1
        raise Recusa, 'pv_do_heroi deve ser um inteiro a partir de 0' unless pv_do_heroi.is_a?(Integer) && pv_do_heroi >= 0
        raise Recusa, 'bichos deve ser uma lista' unless bichos.is_a?(Array)

        semente = mapa.semente.to_i
        origens = mapa.mapa_blocos.where('objetos @> ?', [{ 'encontro' => { 'id' => encontro_id.to_s } }].to_json).to_a
        raise Recusa, 'o encontro não existe ou já fechou' if origens.empty?

        relatos = bichos.index_by { |r| r[:id].to_s }
        pares = origens.map { |b| [b.bc, b.bl] }
        relatos.each_value do |r|
          next unless r[:col].is_a?(Integer) && r[:lin].is_a?(Integer) && r[:col] >= 0 && r[:lin] >= 0
          next unless r[:col] < mapa.width && r[:lin] < mapa.height

          pares << [r[:col].div(MapaBloco::LADO), r[:lin].div(MapaBloco::LADO)]
        end
        mapa.garante_blocos!(pares.uniq)
        blocos = mapa.mapa_blocos.where(id: mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).select(:id))
                     .order(:id).lock.to_a
        objetos = blocos.to_h { |b| [b.id, b.objetos.dup] }
        do_encontro = blocos.flat_map { |b| b.objetos.select { |o| o.dig('encontro', 'id') == encontro_id.to_s }.map { |o| [b, o] } }
        raise Recusa, 'o encontro não existe ou já fechou' if do_encontro.empty?

        dono = do_encontro.first.last['encontro']
        raise Recusa, 'o encontro é de outro sobrevivente' unless dono['sob'] == sobrevivente.id
        raise Recusa, 'o encontro expirou' unless vivo(do_encontro.first.last, agora)
        raise Recusa, 'cedo demais para fechar o encontro' if agora < Time.zone.parse(dono['desde']) + FECHA_APOS_S
        raise Conflito, 'a luta continuou em outro aparelho' if sessao.to_i < dono['sessao'].to_i

        ids = do_encontro.map { |_, o| o['id'] }
        relatos.each_key { |id| raise Recusa, "o bicho #{id} não é deste encontro" unless ids.include?(id) }
        confere_o_teto!(do_encontro, relatos, rodadas, Time.zone.parse(dono['desde']), agora)

        saida = do_encontro.map do |origem, bicho|
          relato = relatos[bicho['id']]
          novo = relato ? aplica(bicho, relato, rodadas, minuto, mapa, blocos) : bicho.except('encontro')
          tira_do_bloco(objetos, origem, bicho)
          bloco_novo = blocos.find { |b| b.tem_a_celula?(novo['col'], novo['lin']) } || origem
          objetos[bloco_novo.id] = objetos[bloco_novo.id] + [novo]
          novo
        end
        blocos.each { |b| CacaNoMundo.grava!(b, objetos[b.id], ator) unless objetos[b.id] == b.objetos }

        { bichos: saida.map { |o| para_api(o, semente, minuto) }, mw5: do_encontro.filter_map { |_, o| o.dig('encontro', 'mw5') }.first, sobrevivente: { pv: cai_no_heroi!(sobrevivente, pv_do_heroi, minuto, mundo) } }
      end
    end

    def trava_o_alvo!(mapa, bc, bl, objeto_id)
      origem = mapa.mapa_blocos.find_by(bc: bc, bl: bl)
      bicho = origem&.objetos&.find { |o| o['tipo'] == MapaBloco::BICHO && o['id'] == objeto_id.to_s }
      raise Recusa, 'o bicho não está aqui' unless bicho

      raio = [BANDO_CEL, alarme_cel(Caca.especie(bicho['especie']))].max
      pares = Servidores::Recursos.blocos_do_raio(mapa, bicho['col'], bicho['lin'], raio)
      mapa.garante_blocos!(pares)
      blocos = mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).order(:id).lock.to_a
      origem = blocos.find { |b| b.bc == bc && b.bl == bl }
      bicho = origem&.objetos&.find { |o| o['tipo'] == MapaBloco::BICHO && o['id'] == objeto_id.to_s }
      raise Recusa, 'o bicho não está aqui' unless bicho

      [blocos, origem, bicho]
    end

    # (doc 54 §11 B3) as rodadas cabem no tempo real e o dano somado cabe nas rodadas (`TetoDaLuta`)
    def confere_o_teto!(do_encontro, relatos, rodadas, desde, agora)
      raise Recusa, 'rodadas demais para o tempo da luta' if rodadas > TetoDaLuta.rodadas_possiveis(desde, agora)

      dano = do_encontro.sum do |_, bicho|
        pv = relatos.dig(bicho['id'], :pv)
        pv.is_a?(Integer) ? [bicho.dig('encontro', 'pv0').to_i - pv, 0].max : 0
      end
      raise Recusa, 'dano demais para as rodadas da luta' if dano > TetoDaLuta.dano_possivel(rodadas)
    end

    # o relato do cliente sobre UM bicho, conferido → o bicho novo (sem o `encontro`)
    def aplica(bicho, relato, rodadas, minuto, mapa, blocos)
      e = bicho['encontro']
      regra = Caca.especie(bicho['especie'])
      pv = relato[:pv]
      col = relato[:col]
      lin = relato[:lin]
      desfecho = relato[:desfecho].to_s
      raise Recusa, 'desfecho desconhecido' unless DESFECHOS.include?(desfecho)
      raise Recusa, 'pv, col e lin devem ser inteiros' unless [pv, col, lin].all? { |n| n.is_a?(Integer) }
      raise Recusa, 'o PV do bicho não sobe' unless pv.between?(0, e['pv0'])
      raise Recusa, 'o abatido tem PV 0' if desfecho == 'abatido' && pv != 0
      raise Recusa, 'quem não caiu tem PV' if desfecho != 'abatido' && pv < 1
      raise Recusa, 'o bicho foi longe demais' if Caca.distancia(e['col0'], e['lin0'], col, lin) > [regra['fuga_cel'].to_i, FUGA_MINIMA_CEL].max * rodadas

      raise Recusa, 'o bicho ficou fora do mapa' unless blocos.any? { |b| b.tem_a_celula?(col, lin) }
      # a grade do motor do cliente não é a do servidor: a célula final recua pela reta até a 1ª livre (a origem, no pior caso)
      col, lin = celula_livre_na_volta(blocos, col, lin, e['col0'], e['lin0'])
      raise Recusa, 'o bicho parou onde não anda' unless col

      novo = bicho.except('encontro').merge('pv' => pv, 'col' => col, 'lin' => lin)
      case desfecho
      when 'abatido' then novo.merge('estado' => 'abatido')
      when 'fugiu'
        novo = novo.merge('fugiu_em' => minuto)
        pv < (bicho['pv_max'] || regra.fetch('pv')) ? sangra(novo, e['col0'], e['lin0'], col, lin, minuto) : novo
      else novo
      end
    end

    def celula_livre_na_volta(blocos, col, lin, col0, lin0)
      Rastro.reta(col, lin, col0, lin0).find do |c, l|
        bloco = blocos.find { |b| b.tem_a_celula?(c, l) }
        bloco && Servidores::Recursos.livre?(bloco, Servidores::Recursos.grades(bloco).merge('ocupadas' => []), Servidores::Recursos::Celula.new(c, l, nil))
      end
    end

    # o sangue (D27): um ponto a cada 2 células na reta (de, até); os 40 mais novos ficam
    def sangra(bicho, de_col, de_lin, col, lin, minuto)
      reta = Rastro.reta(de_col, de_lin, col, lin)
      pontos = reta.each_with_index.select { |_, i| (i % SANGUE_A_CADA).zero? }.map(&:first).map { |c, l| { 'col' => c, 'lin' => l, 'minuto' => minuto } }
      bicho.merge('sangue' => ((bicho['sangue'] || []) + pontos).last(SANGUE_MAXIMO))
    end

    # só baixa (o PV do herói não sobe pelo desfecho); o dano passa pela regra de sempre (cai, morre)
    def cai_no_heroi!(sobrevivente, pv_do_heroi, minuto, mundo)
      dano = sobrevivente.pv - [pv_do_heroi, sobrevivente.pv].min
      # (C6.2d, E3) o TR de CON da concentração foi o do motor, golpe a golpe; o desfecho não testa de novo (cair a 0 PV ainda a encerra)
      Saude.sofre_dano!(sobrevivente, dano: dano, minuto: minuto, mundo: mundo, testa_concentracao: false) if dano.positive?
      sobrevivente.reload.pv
    end

    def tira_do_bloco(objetos, origem, bicho)
      objetos[origem.id] = objetos[origem.id].reject { |o| o['id'] == bicho['id'] }
    end

    def resposta(marca, bichos, semente, minuto)
      expira = expira_em(marca)
      { encontro: { id: marca['id'], expira_em: expira.iso8601, bichos: bichos.map { |o| para_api(o, semente, minuto) } } }
    end

    def para_api(bicho, semente, minuto)
      { id: bicho['id'], bc: bicho['col'].div(MapaBloco::LADO), bl: bicho['lin'].div(MapaBloco::LADO), especie: bicho['especie'],
        col: bicho['col'], lin: bicho['lin'], pv: bicho['pv'], pv_max: bicho['pv_max'] || Caca.especie(bicho['especie']).fetch('pv'),
        temperamento: PopulacaoDaFauna.humor(bicho, semente, minuto)['temperamento'],
        virado: bicho['virado'] == 'o' ? 'esquerda' : 'direita' }
    end
  end
end
