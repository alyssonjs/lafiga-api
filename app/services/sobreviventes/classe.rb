# frozen_string_literal: true

module Sobreviventes
  # A CLASSE do sobrevivente (R6, DD-188; `roteiro-dos-dias.md` §12): o guerreiro, o arqueiro (patrulheiro) e o mago, as 3
  # únicas (catálogo = capacidade). Os números moram em `config/mundo/classes.json`; a classe é do SOBREVIVENTE, não da ficha
  # do VTT (o jogo é independente: `Sheet`, `Klass` e `class_rules.rb` não entram).
  #
  # - **A escolha** (`escolhe!`): uma vez por sobrevivente, só depois da 1ª defesa da vila (`primeira_defesa_em`, R5). A classe
  #   da lista, as perícias da lista certa (diferentes das que ele já tem) e o estilo de luta do guerreiro. O PV passa a ser o
  #   MÁXIMO do dado de vida + mod. de CON (a regra do nível 1; o d8 do sem classe sai) e o PV de agora anda junto.
  # - **A proficiência** (`proficiente_na_arma?`): sem classe, tudo segue como era (proficiente em qualquer arma, o jogador
  #   que ainda não escolheu não piora). Com classe, o +2 no ataque só vale na arma da categoria/tipo da classe (`categoria` e
  #   `arma` dos `props` do item); arma sem `categoria` é improvisada e ninguém soma a proficiência.
  # - **O ataque** (`ataque`): o atributo, a proficiência e o bônus de dano de cada modo (golpe, arremesso, tiro, truque).
  #   O Duelismo (+2) vale no golpe com a arma corpo a corpo de uma mão e as duas mãos da frente livres de outra peça.
  # - **O fôlego** (`retomar_o_folego!`): a ação bônus do guerreiro; volta no descanso curto e no longo.
  #
  # O nível é 1 neste lote: nada sobe de nível e os truques não escalam (nível 5+ fica para depois).
  module Classe
    module_function

    Recusa = Coleta::Recusa

    CONFIG = JSON.parse(File.read(Rails.root.join('config/mundo/classes.json'))).freeze
    CLASSES = CONFIG.fetch('classes').freeze
    IDS = CLASSES.keys.freeze
    TRUQUES = CONFIG.fetch('truques').freeze
    NIVEL = CONFIG.fetch('nivel_inicial')
    CELULA_M = CONFIG.fetch('celula_m')
    RAIO_DE_FOGO = 'raio-de-fogo'
    MAO_MAGICA = 'mao-magica'

    def dados(id)
      CLASSES.fetch(id.to_s) { raise Recusa, "classe desconhecida: #{id.inspect}" }
    end

    # a classe do sobrevivente (o Hash do JSON) ou nil
    def da(sobrevivente)
      id = sobrevivente.classe
      id.present? ? CLASSES[id] : nil
    end

    def nivel(_sobrevivente = nil)
      NIVEL
    end

    # o dado de vida da classe; sem classe, o d8 de sempre (`Saude::DADO_DE_VIDA`)
    def dado_de_vida(sobrevivente)
      da(sobrevivente)&.fetch('dv') || Saude::DADO_DE_VIDA
    end

    # o PV do nível 1: o máximo do dado de vida + mod. de CON (no mínimo 1)
    def pv_do_nivel_1(classe, con)
      [dados(classe).fetch('dv') + Sobrevivente.modificador(con), 1].max
    end

    # os espaços de magia da classe no nível (`espacos` do JSON: por nível, { 'círculo' => total }); {} sem classe ou sem espaço
    def espacos(sobrevivente, nivel = NIVEL)
      tabela = da(sobrevivente)&.fetch('espacos', nil) || {}
      chave = tabela.keys.map(&:to_i).select { |n| n <= nivel }.max
      chave ? tabela.fetch(chave.to_s).transform_values(&:to_i).select { |_, n| n.positive? } : {}
    end

    # as células de um alcance em metros (a célula tem 1,5 m, 5 pés)
    def celulas(metros)
      (metros.to_f / CELULA_M).floor
    end

    def truques(sobrevivente)
      Array(da(sobrevivente)&.fetch('truques'))
    end

    def sabe_o_truque?(sobrevivente, truque)
      truques(sobrevivente).include?(truque.to_s)
    end

    # --- o catálogo e o estado que o cliente lê ---

    def catalogo
      CLASSES.map do |id, c|
        c.slice('nome', 'papel', 'resumo', 'dv', 'salvaguardas', 'armas', 'pericias', 'estilos_de_luta', 'estilo_padrao',
                'caracteristicas').merge('id' => id, 'truques' => c['truques'].map { |t| TRUQUES.fetch(t).merge('id' => t) })
      end
    end

    # a classe como o `Sobrevivente#para_api` a mostra (nil sem classe)
    def para_api(sobrevivente)
      c = da(sobrevivente)
      return nil unless c

      folego = c['folego'] && { dado: c['folego']['dado'], cura: "#{c['folego']['dado']}+#{NIVEL}", gasto: sobrevivente.folego_gasto }
      { id: sobrevivente.classe, nome: c['nome'], papel: c['papel'], nivel: NIVEL, dv: c['dv'], salvaguardas: c['salvaguardas'],
        pericias: sobrevivente.pericias_da_classe, estilo_de_luta: sobrevivente.estilo_de_luta,
        truques: c['truques'], folego: folego }
    end

    # → { aberta:, escolhida:, classes: [...], motivo: } (o que a tela da escolha precisa)
    def estado(sobrevivente)
      aberta = defesa_vencida?(sobrevivente)
      { aberta: aberta && sobrevivente.classe.blank?, escolhida: sobrevivente.classe.present?,
        defesa_vencida: aberta, classes: catalogo, pericias_ja_tem: ja_tem(sobrevivente) }
    end

    # --- a escolha ---

    def defesa_vencida?(sobrevivente)
      mapa = Palicada.mapa_da_vila(sobrevivente.vila)
      mapa&.recursos&.dig('vila_da_coluna', 'primeira_defesa_em').present?
    end

    # as perícias que ele já tem e não valem como escolha da classe (a repetida se troca por outra)
    def ja_tem(sobrevivente)
      (Array(sobrevivente.pericias) + Array(sobrevivente.pericias_mais_tarde)).uniq
    end

    # Escolhe a classe (uma vez). → o sobrevivente atualizado. Recusa: já tem classe, a defesa ainda não foi vencida, classe
    # fora da lista, perícias erradas (a conta, a lista, as repetidas) ou o estilo que a classe não oferece.
    def escolhe!(sobrevivente, classe:, pericias:, estilo: nil)
      sobrevivente.with_lock do
        raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)
        raise Recusa, 'a classe já foi escolhida' if sobrevivente.classe.present?
        raise Recusa, 'a classe se escolhe depois da primeira defesa da vila' unless defesa_vencida?(sobrevivente)
        raise Recusa, 'classe fora da lista' unless IDS.include?(classe.to_s)

        c = dados(classe)
        lista = Array(pericias).map(&:to_s)
        quantas = c['pericias'].fetch('quantas')
        raise Recusa, "escolha #{quantas} perícia(s) diferentes da lista da classe" unless
          lista.size == quantas && lista.uniq.size == quantas && (lista - c['pericias'].fetch('lista')).empty?
        raise Recusa, 'essa perícia você já tem; escolha outra' if (lista & ja_tem(sobrevivente)).any?

        estilo = estilo.presence&.to_s || c['estilo_padrao']
        raise Recusa, 'estilo de luta que a classe não oferece' unless estilo.nil? ? c['estilos_de_luta'].empty? : c['estilos_de_luta'].include?(estilo)

        novo_max = pv_do_nivel_1(classe, sobrevivente.atributos.fetch('con'))
        pv = (sobrevivente.pv + (novo_max - sobrevivente.pv_max)).clamp(1, novo_max)
        sobrevivente.update!(classe: classe.to_s, pericias_da_classe: lista, estilo_de_luta: estilo, pv_max: novo_max, pv: pv,
                             folego_gasto: false)
        sobrevivente
      end
    end

    # --- a proficiência e o ataque ---

    def proficiente_na_arma?(sobrevivente, arma)
      c = da(sobrevivente)
      return true unless c

      props = arma&.props.is_a?(Hash) ? arma.props : {}
      armas = c.fetch('armas')
      armas.fetch('categorias').include?(props['categoria']) || armas.fetch('tipos').include?(props['arma'])
    end

    # nada na outra mão (nem escudo): as duas casas livres
    def mao_livre?(sobrevivente)
      sobrevivente.equipados.where(casa: %w[off_hand shield]).none?
    end

    def duelismo?(sobrevivente, arma, modo)
      props = arma&.props.is_a?(Hash) ? arma.props : {}
      sobrevivente.estilo_de_luta == 'duelismo' && modo.to_s == 'golpe' && !props['distancia'] && !props['duas_maos'] &&
        mao_livre?(sobrevivente) && !(props['dano_duas_maos'].present?)
    end

    # → { atributo:, proficiente:, dano:, bonus_de_dano:, duelismo: } para o ataque com a `arma` no `modo` (golpe, arremesso,
    # tiro). O sem classe fica como era: FOR, proficiente, o dano da arma. O arco usa DES; a arma de duas mãos opcional (o
    # bordão) rola o dado maior quando a outra mão está livre e então não recebe o Duelismo.
    def ataque(sobrevivente, arma, modo)
      props = arma.props
      atributo = %w[tiro].include?(modo.to_s) ? 'dex' : 'str'
      # ACUIDADE (R7, a espada curta): corpo a corpo, vale o melhor entre FOR e DES
      atributo = 'dex' if atributo == 'str' && props['acuidade'] == true && sobrevivente.modificador('dex') > sobrevivente.modificador('str')
      dano = props.fetch('dano')
      dano = props['dano_duas_maos'] if props['dano_duas_maos'].present? && modo.to_s == 'golpe' && mao_livre?(sobrevivente)
      duelo = duelismo?(sobrevivente, arma, modo)
      { atributo: atributo, proficiente: proficiente_na_arma?(sobrevivente, arma), dano: dano,
        bonus_de_dano: duelo ? 2 : 0, duelismo: duelo }
    end

    # o Raio de Fogo: ataque mágico (proficiência + INT), sem arma, 1d10 de fogo e sem o mod. no dano
    def ataque_do_truque(truque)
      t = TRUQUES.fetch(truque.to_s)
      { atributo: t.fetch('atributo'), proficiente: true, dano: t.fetch('dano'), bonus_de_dano: 0, duelismo: false,
        alcance_cel: celulas(t.fetch('alcance_m')) }
    end

    # --- a Mão Mágica ---

    # A Mão Mágica (truque do mago): pega um coletável SOLTO a até 9 m (6 células) de (col, lin) e o traz ao inventário, como
    # se o sobrevivente o colhesse (`ColetaNoMundo.coleta!`, a mesma agenda e a mesma carga). Árvore e pedra (o que pede
    # ferramenta) não vêm: a mão não corta nem quebra. → o mesmo que o `coleta!` (+ `truque` e `distancia_cel`)
    def mao_magica!(sobrevivente, mapa:, bc:, bl:, objeto_id:, col:, lin:, minuto:, mundo:, ator: nil)
      raise Recusa, 'você não sabe esse truque' unless sabe_o_truque?(sobrevivente, MAO_MAGICA)

      alcance = celulas(TRUQUES.fetch(MAO_MAGICA).fetch('alcance_m'))
      objeto = mapa.mapa_blocos.find_by(bc: bc, bl: bl)&.objetos&.find { |o| o['id'] == objeto_id.to_s }
      raise Recusa, 'não há o que pegar aqui' unless objeto && objeto['tipo'] == MapaBloco::COLETAVEL

      distancia = Caca.distancia(col, lin, objeto['col'].to_i, objeto['lin'].to_i)
      raise Recusa, 'longe demais para a Mão Mágica' if distancia > alcance

      feito = ColetaNoMundo.coleta!(sobrevivente, mapa: mapa, bc: bc, bl: bl, objeto_id: objeto_id, minuto: minuto, mundo: mundo,
                                                  ator: ator)
      feito.merge(truque: MAO_MAGICA, distancia_cel: distancia)
    end

    # --- o fôlego do guerreiro ---

    def folego?(sobrevivente)
      da(sobrevivente)&.fetch('folego').present?
    end

    # O descanso longo (e a virada do dia) devolve o fôlego; é o que se junta aos atributos do fim do descanso.
    def recarga_do_descanso_longo
      { 'folego_gasto' => false }
    end

    # Retomar o Fôlego: ação bônus, 1d10 + nível em PV, sem passar do máximo; um uso até o próximo descanso. → { pv:, cura:, rolagem: }
    def retomar_o_folego!(sobrevivente, minuto:)
      sobrevivente.with_lock do
        raise Recusa, 'a sua classe não tem Retomar o Fôlego' unless folego?(sobrevivente)
        raise Recusa, 'o sobrevivente não está de pé' unless Saude.de_pe?(sobrevivente)
        raise Recusa, 'o fôlego já foi usado; volta no descanso curto ou longo' if sobrevivente.folego_gasto
        raise Recusa, 'os PV já estão cheios' if sobrevivente.pv >= sobrevivente.pv_max

        dado = da(sobrevivente).dig('folego', 'dado')
        usos = sobrevivente.folego_usos + 1
        rolagem = Dados::Rola.call(
          expressao: dado, chave: "folego:sob-#{sobrevivente.id}:uso-#{usos}", fonte: :hmac,
          detalhe: { 'retomar_o_folego' => true, 'nivel' => NIVEL },
          contexto: { 'sobrevivente_id' => sobrevivente.id, 'minuto' => minuto },
        )
        cura = rolagem.total + NIVEL
        sobrevivente.update!(folego_gasto: true, folego_usos: usos)
        conta = Saude.cura!(sobrevivente, cura: cura)
        { pv: conta['pv'], cura: cura, rolagem_id: rolagem.id, chave: rolagem.chave }
      end
    end

    # o descanso curto devolve o fôlego (o curto não precisa de PV faltando se o único gasto foi o fôlego)
    def folego_a_recarregar?(sobrevivente)
      folego?(sobrevivente) && sobrevivente.folego_gasto
    end
  end
end
