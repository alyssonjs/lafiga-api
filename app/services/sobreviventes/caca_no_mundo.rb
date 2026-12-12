# frozen_string_literal: true

module Sobreviventes
  # O bicho no bloco, o ataque selado e a volta pela agenda. Trava o sobrevivente antes dos blocos.
  module CacaNoMundo
    module_function

    Recusa = Caca::Recusa
    LADO = MapaBloco::LADO

    def espanta!(sobrevivente, mapa:, bc:, bl:, objeto_id:, col:, lin:, minuto:, ator: nil, agora: Time.current)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        blocos, bloco, bicho = trava_o_bicho!(mapa, bc, bl, objeto_id)
        raise Recusa, 'o bicho está em combate' if EncontroDaCaca.travado?(bicho, agora)

        # (doc 52 C1) só o PASSIVO foge (o neutro avisa e fica; o agressivo ataca), e o bicho escondido não se espanta
        humor = PopulacaoDaFauna.humor(bicho, mapa.semente.to_i, minuto)
        # (doc 52 C3, D41) o alarme de um encontro por perto dobra o alerta por 30 min
        alerta = humor['alerta_cel'] * (bicho['alerta_ate'].to_i > minuto ? 2 : 1)
        # (doc 52 C5) os Passos sem Pegadas: o bicho só nota o herói da METADE do alcance (arredondada para cima, no mínimo 1);
        # (C6.1) valem também para quem anda a até 6 células de quem conjurou
        alerta = [(alerta / 2.0).ceil, 1].max if MagiaDaCaca.passos_valem?(sobrevivente, minuto, mapa_id: mapa.id, col: col, lin: lin)
        # (doc 52 C5) o bicho manso (Amizade Animal) não foge
        if humor['temperamento'] == 'passivo' && bicho['estado'] == 'vivo' && !MagiaDaCaca.manso_no_grupo?(sobrevivente, bicho['id'], minuto) &&
           PopulacaoDaFauna.a_vista?(bicho, mapa.semente.to_i, minuto) &&
           Caca.distancia(col, lin, bicho['col'], bicho['lin']) <= alerta
          bicho, = foge!(mapa, blocos, bloco, bicho, col, lin, minuto, ator)
        end
        { bicho: bicho }
      end
    end

    # O ataque do jogador (L1.15b; R6, as classes). Os modos: `golpe` (corpo a corpo, FOR), `arremesso` (a arma sai da mão e cai no
    # chão), `tiro` (o arco curto com a flecha da mochila, DES; a flecha atirada cai e metade se recolhe) e `truque` (o Raio de
    # Fogo, ataque mágico com INT, só de quem o sabe). O +2 da proficiência só entra se ele for proficiente na arma (sem classe,
    # sempre: o jogador que ainda não escolheu não piora, `Classe.proficiente_na_arma?`); o Duelismo soma +2 no dano do golpe.
    def ataca!(sobrevivente, mapa:, bc:, bl:, objeto_id:, col:, lin:, modo:, minuto:, mundo:, agora:, ator: nil, truque: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        blocos, bloco, bicho = trava_o_bicho!(mapa, bc, bl, objeto_id)
        chave = "caca:sob-#{sobrevivente.id}:t-#{Caca.janela(agora)}"
        raise Recusa, 'espere o fôlego' if Dados::Rolagem.exists?(chave: chave)
        raise Recusa, 'o bicho já caiu' unless bicho['estado'] == 'vivo'
        raise Recusa, 'o bicho está em combate' if EncontroDaCaca.travado?(bicho, agora)
        raise Recusa, 'o bicho não está à vista' unless PopulacaoDaFauna.a_vista?(bicho, mapa.semente.to_i, minuto)

        # (doc 52 C5) ferir o manso acaba a amizade
        MagiaDaCaca.apaga_a_amizade!(sobrevivente, bicho['id'])
        distancia = Caca.distancia(col, lin, bicho['col'], bicho['lin'])
        if modo.to_s == 'truque'
          raise Recusa, 'você não sabe esse truque' unless truque.to_s == Classe::RAIO_DE_FOGO && Classe.sabe_o_truque?(sobrevivente, truque)

          arma = nil
          ataque = Classe.ataque_do_truque(truque)
          raise Recusa, 'longe demais' if distancia > ataque.fetch(:alcance_cel)

          desvantagem = false
        else
          arma = sobrevivente.equipados.includes(:item).find_by(casa: 'main_hand')&.item
          raise Recusa, 'sem arma na mão' unless arma && arma.props.is_a?(Hash) && arma.props['dano'].present?
          raise Recusa, 'a arma não atira' if modo.to_s == 'tiro' && arma.props['municao'].blank?
          raise Recusa, 'sem flecha na mochila' if modo.to_s == 'tiro' && Inventario.quantidades(sobrevivente)[arma.props['municao']].to_i < 1

          ataque = Classe.ataque(sobrevivente, arma, modo)
          desvantagem = confere_alcance!(modo, arma.props, distancia)
        end
        regra = Caca.especie(bicho['especie'])
        contexto = { 'mundo_id' => mundo.id, 'sobrevivente_id' => sobrevivente.id, 'mapa_id' => mapa.id,
                     'objeto_id' => bicho['id'], 'causa' => 'caca', 'minuto' => minuto }
        dado = Dados::Teste.call(chave: chave, atributo: sobrevivente.modificador(ataque.fetch(:atributo)), proficiencia: 2,
                                proficiente: ataque.fetch(:proficiente), cd: regra['ca'],
                                vantagem: desvantagem ? 'desvantagem' : 'normal', fonte: :hmac, contexto: contexto)
        # Dados::Teste calcula a CD, mas no ataque o 20 e o 1 naturais prevalecem.
        natural = dado.detalhe.fetch('natural')
        acertou = natural == 20 || (natural != 1 && dado.total >= regra['ca'])
        critico = natural == 20
        dano = if acertou
                 mod = modo.to_s == 'truque' ? 0 : sobrevivente.modificador(ataque.fetch(:atributo)) + ataque.fetch(:bonus_de_dano)
                 dano_da_arma(ataque.fetch(:dano), sobrevivente, critico, chave, contexto, mod: mod)
               else 0
               end
        antigo_col, antigo_lin = bicho.values_at('col', 'lin')
        bicho = bicho.merge('pv' => [bicho['pv'] - dano, 0].max) if acertou
        abatido = bicho['pv'].zero?
        bicho = bicho.merge('estado' => 'abatido') if abatido
        fugiu = false
        if abatido
          grava!(bloco, troca(bloco.objetos, bicho), ator)
        elsif PopulacaoDaFauna.humor(bicho, mapa.semente.to_i, minuto)['temperamento'] != 'passivo'
          grava!(bloco, troca(bloco.objetos, bicho), ator) if acertou
        else
          bicho, fugiu = foge!(mapa, blocos, bloco, bicho, col, lin, minuto, ator)
          grava!(bloco, troca(bloco.objetos, bicho), ator) if acertou && !fugiu
        end
        if modo.to_s == 'arremesso'
          sobrevivente.equipados.find_by(casa: 'main_hand')&.destroy!
          Inventario.tira!(sobrevivente, arma.api_index => 1)
          arma_no_chao = { 'id' => "arma-#{sobrevivente.id}-#{antigo_col}-#{antigo_lin}-#{dado.id}",
                           'tipo' => MapaBloco::COLETAVEL, 'coletavel' => 'arma_no_chao', 'item' => arma.api_index,
                           'col' => antigo_col, 'lin' => antigo_lin }
          grava!(bloco, bloco.objetos + [arma_no_chao], ator)
        end
        flecha = modo.to_s == 'tiro' ? gasta_a_flecha!(sobrevivente, arma, bloco, dado, antigo_col, antigo_lin, ator) : nil
        { ataque: { acertou: acertou, critico: critico, natural: natural, total: dado.total, ca: regra['ca'],
                    dano: dano, desvantagem: desvantagem, abatido: abatido, fugiu: fugiu,
                    modo: modo.to_s, proficiente: ataque.fetch(:proficiente), duelismo: ataque.fetch(:duelismo),
                    flecha: flecha, rolagem_id: dado.id, chave: dado.chave }, bicho: bicho }
      end
    end

    # A flecha atirada sai da mochila; METADE se recolhe, e quem decide é a rolagem do ataque (par = recolhe), não um sorteio do
    # cliente: a que se salva cai no chão da célula do alvo como `arma_no_chao`, igual à lança arremessada.
    # → { recolhivel:, id: } (`id` só quando caiu no chão)
    def gasta_a_flecha!(sobrevivente, arma, bloco, dado, col, lin, ator)
      municao = arma.props.fetch('municao')
      Inventario.tira!(sobrevivente, municao => 1)
      return { recolhivel: false, id: nil } unless dado.id.even?

      no_chao = { 'id' => "flecha-#{sobrevivente.id}-#{col}-#{lin}-#{dado.id}", 'tipo' => MapaBloco::COLETAVEL,
                  'coletavel' => 'arma_no_chao', 'item' => municao, 'col' => col, 'lin' => lin }
      grava!(bloco, bloco.objetos + [no_chao], ator)
      { recolhivel: true, id: no_chao['id'] }
    end

    # O ABATE (doc 52 C4): carnear, esfolar, veneno ou troféu da carcaça (`Abate`). A carcaça FICA no bloco com o `abate` dela
    # até a agenda repovoar (marcada na 1ª ação); o lobo marca a matilha ausente na 1ª também.
    # → { abate: { acao:, teste:, ganho:, minutos:, resta:, estado:, envenenado: } }
    def abate!(sobrevivente, mapa:, bc:, bl:, objeto_id:, col:, lin:, acao:, minuto:, mundo:, ator: nil)
      sobrevivente.with_lock do
        de_pe!(sobrevivente)
        mapa.lock!
        bloco = mapa.mapa_blocos.lock.find_by(bc: bc, bl: bl)
        bicho = bloco&.objetos&.find { |o| o['tipo'] == MapaBloco::BICHO && o['id'] == objeto_id.to_s }
        Ocupacao.confere!(mundo, sobrevivente, minuto)
        raise Recusa, 'o bicho não está aqui' unless bicho
        raise Recusa, 'o bicho não está abatido' unless bicho['estado'] == 'abatido'
        raise Recusa, 'longe demais' if Caca.distancia(col, lin, bicho['col'], bicho['lin']) > 1

        novo, resposta, primeira = Abate.faz!(sobrevivente, bicho, acao: acao, minuto: minuto, mundo: mundo, mapa_id: mapa.id)
        grava!(bloco, troca(bloco.objetos, novo), ator)
        if primeira
          Matilha.marca_esfolado!(mapa, bicho['id']) if bicho['especie'] == 'lobo'
          Mundo::Agenda::Marca.call(
            mundo, minuto: PopulacaoDaFauna.volta_em(Caca.especie(bicho['especie']), minuto), tipo: Mundo::Agenda::Repovoa::TIPO,
            chave: "repovoa:mapa-#{mapa.id}:#{bicho['id']}:min-#{minuto}",
            dados: { 'battle_map_id' => mapa.id, 'bicho' => bicho, 'esfolado_em' => minuto },
          )
        end
        if resposta[:minutos].positive?
          ate = minuto + resposta[:minutos]
          Ocupacao.marca!(mundo, sobrevivente, ate: ate, causa: "abate:#{bicho['id']}:#{acao}", desde: minuto)
          resposta[:ocupado_ate] = ate
        end
        { abate: resposta }
      end
    end

    def poe!(mapa, col:, lin:, especie:, ator: nil)
      regra = Caca.especie(especie)
      raise Recusa, 'fora do mapa' unless col.between?(0, mapa.width - 1) && lin.between?(0, mapa.height - 1)

      mapa.garante_blocos!([[col.div(LADO), lin.div(LADO)]])
      bloco = mapa.mapa_blocos.lock.find_by(bc: col.div(LADO), bl: lin.div(LADO))
      raise Recusa, 'fora do mapa' unless bloco&.tem_a_celula?(col, lin)
      celula = Servidores::Recursos::Celula.new(col, lin, nil)
      raise Recusa, 'o chão está ocupado' unless Servidores::Recursos.livre?(bloco, Servidores::Recursos.grades(bloco), celula)

      bicho = novo_bicho(especie, col, lin, regra)
      grava!(bloco, bloco.objetos + [bicho], ator)
      { bicho: bicho }
    end

    def novo_bicho(especie, col, lin, regra = Caca.especie(especie))
      { 'id' => "bicho-#{especie}-#{col}-#{lin}", 'tipo' => MapaBloco::BICHO, 'especie' => especie.to_s,
        'col' => col, 'lin' => lin, 'casa_col' => col, 'casa_lin' => lin, 'pv' => regra.fetch('pv'),
        'estado' => 'vivo', 'virado' => 's' }
    end

    # A agenda repõe na casa; o mesmo evento reprocessado não duplica o bicho.
    def devolve!(mapa_id:, bicho:, minuto: nil)
      mapa = BattleMap.find_by(id: mapa_id)
      return :sem_mapa unless mapa

      tira_a_carcaca!(mapa, bicho)
      return Matilha.devolve!(mapa, bicho['id'], minuto: minuto) if bicho['especie'] == 'lobo'

      col, lin = bicho.values_at('casa_col', 'casa_lin')
      mapa.garante_blocos!([[col.div(LADO), lin.div(LADO)]])
      bloco = mapa.mapa_blocos.lock.find_by(bc: col.div(LADO), bl: lin.div(LADO))
      return :sem_bloco unless bloco
      return :ja_estava if bloco.objetos.any? { |o| o['id'] == bicho['id'] }

      # o do território volta com o id, o território e o índice dele (a população o acha de novo)
      novo = novo_bicho(bicho['especie'], col, lin).merge(bicho.slice('id', 'territorio', 'indice'))
      grava!(bloco, bloco.objetos + [novo], nil)
      :voltou
    end

    # a carcaça (o abatido com `abate`) do bicho que volta sai do bloco onde ficou (a posição do bicho no 1º abate)
    def tira_a_carcaca!(mapa, bicho)
      bloco = mapa.mapa_blocos.lock.find_by(bc: bicho['col'].div(LADO), bl: bicho['lin'].div(LADO))
      return unless bloco&.objetos&.any? { |o| o['id'] == bicho['id'] && o['abate'] }

      grava!(bloco, bloco.objetos.reject { |o| o['id'] == bicho['id'] && o['abate'] }, nil)
    end

    def trava_o_bicho!(mapa, bc, bl, objeto_id)
      origem = mapa.mapa_blocos.find_by(bc: bc, bl: bl)
      bicho = origem&.objetos&.find { |o| o['tipo'] == MapaBloco::BICHO && o['id'] == objeto_id.to_s }
      raise Recusa, 'o bicho não está aqui' unless bicho

      raio = Caca.especie(bicho['especie']).fetch('fuga_cel')
      pares = Servidores::Recursos.blocos_do_raio(mapa, bicho['col'], bicho['lin'], raio)
      mapa.garante_blocos!(pares)
      blocos = mapa.mapa_blocos.where(bc: pares.map(&:first).uniq, bl: pares.map(&:last).uniq).order(:id).lock.to_a
      origem = blocos.find { |b| b.bc == bc && b.bl == bl }
      bicho = origem&.objetos&.find { |o| o['tipo'] == MapaBloco::BICHO && o['id'] == objeto_id.to_s }
      raise Recusa, 'o bicho não está aqui' unless bicho

      [blocos, origem, bicho]
    end

    def foge!(mapa, blocos, origem, bicho, jogador_col, jogador_lin, minuto, ator)
      dx = bicho['col'] <=> jogador_col
      dy = bicho['lin'] <=> jogador_lin
      return [bicho, false] if dx.zero? && dy.zero?

      regra = Caca.especie(bicho['especie'])
      grades = blocos.to_h { |bloco| [[bloco.bc, bloco.bl], Servidores::Recursos.grades(bloco)] }
      destino = regra.fetch('fuga_cel').downto(1).filter_map do |n|
        col = bicho['col'] + dx * n
        lin = bicho['lin'] + dy * n
        bloco = blocos.find { |b| b.tem_a_celula?(col, lin) }
        next unless bloco

        celula = Servidores::Recursos::Celula.new(col, lin, nil)
        [bloco, col, lin] if Servidores::Recursos.livre?(bloco, grades.fetch([bloco.bc, bloco.bl]), celula)
      end.first
      return [bicho, false] unless destino

      alvo, col, lin = destino
      virado = dx.abs >= dy.abs ? (dx.positive? ? 'l' : 'o') : (dy.positive? ? 's' : 'n')
      novo = bicho.merge('col' => col, 'lin' => lin, 'virado' => virado, 'fugiu_em' => minuto)
      # (doc 52 C3, D27) o bicho ferido que foge deixa sangue pelo caminho
      novo = EncontroDaCaca.sangra(novo, bicho['col'], bicho['lin'], col, lin, minuto) if bicho['pv'] < (bicho['pv_max'] || regra.fetch('pv'))
      if alvo.id == origem.id
        grava!(origem, troca(origem.objetos, novo), ator)
      else
        grava!(origem, origem.objetos.reject { |o| o['id'] == bicho['id'] }, ator)
        grava!(alvo, alvo.objetos + [novo], ator)
      end
      [novo, true]
    end

    def confere_alcance!(modo, props, distancia)
      case modo.to_s
      when 'golpe'
        raise Recusa, 'longe demais' if distancia > 1
        false
      when 'arremesso'
        alcance = props['arremesso_m']
        raise Recusa, 'a arma não pode ser arremessada' unless alcance.is_a?(Array) && alcance.size == 2
        normal, longo = alcance.map { |metros| (metros.to_f / 1.5).floor }
        raise Recusa, 'longe demais' if distancia > longo
        distancia > normal
      when 'tiro'
        alcance = props['alcance_m']
        raise Recusa, 'a arma não atira' unless alcance.is_a?(Array) && alcance.size == 2
        normal, longo = alcance.map { |metros| (metros.to_f / 1.5).floor }
        raise Recusa, 'longe demais' if distancia > longo
        distancia > normal
      else
        raise Recusa, 'modo de ataque desconhecido'
      end
    end

    # O dano: os dados da arma (dobrados no crítico) + o `mod` (FOR/DES e o Duelismo; no truque, 0), no mínimo 1.
    def dano_da_arma(expressao, sobrevivente, critico, chave, contexto, mod: sobrevivente.modificador('str'))
      partes = /\A(\d+)d(\d+)\z/.match(expressao.to_s)
      raise Recusa, 'dano da arma inválido' unless partes

      dados = "#{partes[1].to_i * (critico ? 2 : 1)}d#{partes[2]}"
      rolagem = Dados::Rola.call(expressao: dados, chave: "#{chave}:dano", fonte: :hmac, contexto: contexto)
      [rolagem.total + mod, 1].max
    end

    def de_pe!(sobrevivente)
      raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)
    end

    def troca(objetos, novo)
      objetos.map { |o| o['id'] == novo['id'] ? novo : o }
    end

    def grava!(bloco, objetos, ator)
      bloco.objetos = objetos
      bloco.versao += 1
      bloco.avisa_depois_do_commit!(ator: ator)
      raise Recusa, bloco.errors.full_messages.join('; ') unless bloco.save
    end
  end
end
