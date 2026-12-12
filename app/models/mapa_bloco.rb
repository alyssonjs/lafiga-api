# frozen_string_literal: true

# Um BLOCO do mapa da vila (L1.2; plano B3, B8 e D5): `LADO`×`LADO` células de um `BattleMap` em blocos. Guarda as
# GRADES do mundo gerado e os objetos ESPARSOS que moram nele. O formato (a versão 2, de 10/10: o gerador v3 da J3) é o
# de `config/mundo/mapa_blocos.json`, o mesmo que o front confere (`lpcMapa/blocosDoServidor.ts`).
#
# - **As grades** (`terreno.grades`, em base64): o CHÃO nos vértices — (colunas + 1) × (linhas + 1), a borda repete a do
#   vizinho, para cada bloco desenhar o seu chão sozinho — e, nas células, a ZONA, a ÁGUA, a VIA, a COLISÃO (o código é o
#   índice no vocabulário de cada uma) e o NÍVEL (0 a 3, mais o bit da falésia).
# - **Os objetos:** cada um mora no bloco do seu PÉ (a célula de `col`/`lin`; na construção, a do canto de baixo à
#   esquerda da pegada), então dois blocos nunca têm o mesmo objeto. O que passa da borda (a copa, a parede) o cliente
#   desenha com os vizinhos que já tem.
# - **O contrato é SEMÂNTICO** (a C0 de `jogo/composicao-do-mapa.md`): o bloco guarda o que a coisa É — o chão pelo nome,
#   a árvore pela espécie, a pedra pelo porte, o recurso, o bicho, a construção, o lugar — e a arte escolhe como ela
#   aparece. Nenhum PNG no estado do mundo: a folha, o recorte e a variante do desenho são recusados.
class MapaBloco < ApplicationRecord
  FORMATO = JSON.parse(File.read(Rails.root.join('config/mundo/mapa_blocos.json'))).freeze
  VERSAO_DO_FORMATO = FORMATO.fetch('versao_do_formato')
  LADO = FORMATO.fetch('lado')
  CHAO = FORMATO.fetch('chao').freeze
  GRADES = FORMATO.fetch('grades').freeze
  # o vocabulário das grades das células (o nível é à parte: 0 a NIVEIS - 1, mais o bit da FALESIA)
  VOCABULARIO_DAS_GRADES = GRADES.except('nivel').freeze
  NIVEIS = GRADES.dig('nivel', 'niveis')
  FALESIA = GRADES.dig('nivel', 'falesia')
  NOMES_DAS_GRADES = (['chao'] + GRADES.keys).freeze
  # o COLETÁVEL (L1.12) é do servidor por enquanto: o vocabulário mora em `config/mundo/coleta.json` e entra no
  # `mapa_blocos.json` quando a frente do mapa o espelhar no `blocosDoServidor.ts` (o front descarta o tipo que não
  # conhece, então o bloco com coletável já carrega hoje)
  COLETAVEL = 'coletavel'
  # a PEÇA do acampamento (L1.13: a fogueira e o alpendre, postas pelo kit do inventário) também é do servidor por
  # enquanto, pelo mesmo caminho do coletável: o vocabulário em `config/mundo/termica.json`
  PECA = 'peca'
  BICHO = 'bicho'
  TIPOS = (FORMATO.fetch('tipos_de_objeto') + [COLETAVEL, PECA, BICHO]).freeze
  ESPECIES = FORMATO.fetch('especies_de_arvore').freeze
  MINERIOS = FORMATO.fetch('minerios').freeze
  FRENTES = FORMATO.fetch('frentes').freeze
  PX_POR_CELULA = 32
  # teto por bloco, para proteger o JSONB e o broadcast (a mata fechada de Argoba dá ~300 por bloco)
  MAX_OBJETOS = 3000
  # os campos inteiros que cada tipo de objeto precisa (além de `id` e `tipo`)
  INTEIROS = {
    'arvore' => %w[col lin],
    'pedra' => %w[col lin],
    'recurso' => %w[col lin raio],
    'animal' => %w[col lin quantos raio],
    'construcao' => %w[col lin colunas linhas],
    'lugar' => %w[col lin raio],
    COLETAVEL => %w[col lin],
    PECA => %w[col lin],
    BICHO => %w[col lin casa_col casa_lin pv],
  }.freeze
  # o estado da peça: os minutos de jogo e as contagens (inteiros a partir de 0) e os sim/não
  # estoque/estoque_max/individuo: o veio de ferro (R7); plantado_em/colhe_em/rende: o canteiro; resiste: a paliçada reforçada
  INTEIROS_DA_PECA = %w[combustivel_min desde apaga_em molhada_ate posta_em posta_por lugares faixas camas colunas linhas
                        estoque estoque_max individuo plantado_em colhe_em rende resiste].freeze
  BOOLEANOS_DA_PECA = %w[acesa coifa aberto].freeze
  # o rumo do trecho da paliçada na malha 45° (R4): `u` (NE-SO) ou `v` (NO-SE)
  RUMOS_DA_PECA = %w[u v].freeze
  # o vocabulário de cada tipo: o campo e os valores que o mundo conhece
  VOCABULARIO = {
    'arvore' => { 'especie' => ESPECIES },
    'pedra' => { 'porte' => FORMATO.fetch('portes_de_pedra') },
    'recurso' => { 'recurso' => FORMATO.fetch('recursos') },
    'animal' => { 'especie' => FORMATO.fetch('animais') },
    'construcao' => { 'construcao' => FORMATO.fetch('construcoes') },
    'lugar' => { 'lugar' => FORMATO.fetch('lugares') },
    COLETAVEL => { 'coletavel' => Sobreviventes::Coleta::COLETAVEIS.keys },
    PECA => { 'peca' => Sobreviventes::Termica::PECAS.keys },
    BICHO => { 'especie' => Sobreviventes::Caca::ESPECIES.keys, 'estado' => %w[vivo abatido],
               'virado' => %w[n s l o] },
  }.freeze
  # o que é da ARTE e não entra no bloco: o desenho, a folha, o recorte, a variante
  DA_ARTE = %w[folha ret variante desenho imagem].freeze

  belongs_to :battle_map

  validates :bc, :bl, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :bc, uniqueness: { scope: %i[battle_map_id bl] }
  validates :versao, numericality: { only_integer: true, greater_than: 0 }
  validate :dentro_do_mapa
  validate :terreno_bem_formado
  validate :objetos_bem_formados

  # O AVISO DEPOIS DO COMMIT (L1.12): quem muda o bloco dentro de uma transação maior (a coleta, com o inventário; a volta
  # pela agenda, com o evento) marca `avisa_depois_do_commit!` antes do `save!`, e o `bloco_mudou` só sai quando tudo
  # entrou: quem recarrega já lê o bloco novo. O `MapaBlocos::Grava` segue avisando por conta própria.
  after_commit :avisa_que_mudou, if: -> { @avisa_depois_do_commit }

  def avisa_depois_do_commit!(ator: nil)
    @avisa_depois_do_commit = true
    @ator_do_aviso = ator
  end

  # o código da célula (col, lin) do MAPA numa grade das células deste bloco, pelo nome no vocabulário (`zona`, `agua`…)
  def na_grade(nome, col, lin)
    bytes = Base64.strict_decode64(terreno.dig('grades', nome.to_s))
    codigo = bytes.getbyte((lin - bl * LADO) * colunas + (col - bc * LADO))
    VOCABULARIO_DAS_GRADES.fetch(nome.to_s)[codigo]
  end

  # O CHÃO da célula (col, lin), pelo nome (`terra`, `areia`, `grama`…): o chão mora nos VÉRTICES, então a célula leva o
  # chão que mais se repete nos 4 cantos dela; no empate, o do canto de cima à esquerda.
  def chao_da_celula(col, lin)
    bytes = Base64.strict_decode64(terreno.dig('grades', 'chao'))
    c = col - bc * LADO
    l = lin - bl * LADO
    largura = colunas + 1
    cantos = [[c, l], [c + 1, l], [c, l + 1], [c + 1, l + 1]].map { |x, y| bytes.getbyte(y * largura + x) }
    codigo = cantos.max_by { |k| [cantos.count(k), -cantos.index(k)] }
    CHAO.fetch(codigo)
  end

  # a célula (col, lin) do mapa é deste bloco?
  def tem_a_celula?(col, lin)
    col.div(LADO) == bc && lin.div(LADO) == bl && col < battle_map.width && lin < battle_map.height
  end

  # os blocos da janela de `raio` em volta de (bc, bl), por linha e coluna (a borda do mapa corta a janela)
  scope :na_janela, ->(bc, bl, raio) { where(bc: (bc - raio)..(bc + raio), bl: (bl - raio)..(bl + raio)).order(:bl, :bc) }

  # as células deste bloco (o da última coluna e o da última linha podem ser menores)
  def colunas
    [LADO, battle_map.width - bc * LADO].min
  end

  def linhas
    [LADO, battle_map.height - bl * LADO].min
  end

  # os bytes de uma grade: o chão é dos vértices; as outras, das células
  def bytes_da_grade(nome)
    nome == 'chao' ? (colunas + 1) * (linhas + 1) : colunas * linhas
  end

  def para_api
    { bc: bc, bl: bl, versao: versao, terreno: terreno, objetos: objetos }
  end

  # quantos blocos o mapa tem, contando os menores da borda
  def self.blocos_no_mapa(mapa)
    ((mapa.width + LADO - 1) / LADO) * ((mapa.height + LADO - 1) / LADO)
  end

  # o terreno VAZIO do bloco (bc, bl) do mapa: as grades do tamanho certo, todas no código 0 (ou o `chao` dado). Para os
  # testes e para quem cria um bloco à mão
  def self.terreno_vazio(mapa, bc, bl, chao: 0)
    colunas = [LADO, mapa.width - bc * LADO].min.clamp(0, LADO)
    linhas = [LADO, mapa.height - bl * LADO].min.clamp(0, LADO)
    celulas = Base64.strict_encode64("\x00".b * (colunas * linhas))
    grades = { 'chao' => Base64.strict_encode64(chao.chr.b * ((colunas + 1) * (linhas + 1))) }
    GRADES.each_key { |nome| grades[nome] = celulas }
    { 'grades' => grades }
  end

  # a célula do PÉ de um objeto, presa dentro do mapa: é ela que diz em que bloco ele mora
  def self.celula_do_pe(objeto, colunas_do_mapa, linhas_do_mapa)
    [objeto['col'].clamp(0, colunas_do_mapa - 1), objeto['lin'].clamp(0, linhas_do_mapa - 1)]
  end

  private

  def avisa_que_mudou
    @avisa_depois_do_commit = false
    MapRealtime::Broadcaster.bloco_mudou(battle_map, self, actor: @ator_do_aviso)
  end

  def dentro_do_mapa
    return unless battle_map && bc.is_a?(Integer) && bl.is_a?(Integer)
    return if bc >= 0 && bl >= 0 && bc * LADO < battle_map.width && bl * LADO < battle_map.height

    errors.add(:base, "o bloco #{bc},#{bl} fica fora do mapa")
  end

  def terreno_bem_formado
    grades = terreno.is_a?(Hash) ? terreno['grades'] : nil
    unless grades.is_a?(Hash)
      return errors.add(:terreno, "deve ser { grades: { #{NOMES_DAS_GRADES.join(', ')} } } (o formato #{VERSAO_DO_FORMATO})")
    end

    faltam = NOMES_DAS_GRADES - grades.keys
    sobram = grades.keys - NOMES_DAS_GRADES
    return errors.add(:terreno, "faltam as grades #{faltam.join(', ')}") if faltam.any?
    return errors.add(:terreno, "grade desconhecida: #{sobram.join(', ')}") if sobram.any?
    return unless battle_map && errors[:base].empty?

    NOMES_DAS_GRADES.each { |nome| confere_a_grade(nome, grades[nome]) }
  end

  def confere_a_grade(nome, texto)
    bytes = texto.is_a?(String) ? Base64.strict_decode64(texto) : nil
    return errors.add(:terreno, "a grade #{nome} não é base64") unless bytes
    return errors.add(:terreno, "a grade #{nome} deve ter #{bytes_da_grade(nome)} bytes") unless bytes.bytesize == bytes_da_grade(nome)

    erro = erro_dos_valores(nome, bytes.bytes)
    errors.add(:terreno, erro) if erro
  rescue ArgumentError
    errors.add(:terreno, "a grade #{nome} não é base64")
  end

  # todo código dentro do vocabulário da grade; o nível de 0 a NIVEIS - 1, mais o bit da falésia
  def erro_dos_valores(nome, valores)
    if nome == 'nivel'
      ruim = valores.find { |v| (v & ~FALESIA) >= NIVEIS }
      return ruim && "a grade nivel tem o valor #{ruim}: o nível vai de 0 a #{NIVEIS - 1} (+ #{FALESIA}, a falésia)"
    end

    limite = nome == 'chao' ? CHAO.size : VOCABULARIO_DAS_GRADES.fetch(nome).size
    maior = valores.max
    "a grade #{nome} tem o código #{maior}, fora do vocabulário (#{limite} valores)" if maior && maior >= limite
  end

  def objetos_bem_formados
    return errors.add(:objetos, 'deve ser uma lista') unless objetos.is_a?(Array)
    return errors.add(:objetos, "no máximo #{MAX_OBJETOS} por bloco") if objetos.size > MAX_OBJETOS

    ids = Set.new
    objetos.each do |o|
      erro = erro_do_objeto(o, ids)
      next ids << o['id'] unless erro

      errors.add(:objetos, erro)
      break
    end
  end

  def erro_do_objeto(o, ids)
    return 'cada objeto é um mapa' unless o.is_a?(Hash)
    return 'objeto sem id' unless o['id'].is_a?(String) && o['id'].present? && o['id'].size <= 80
    return "id repetido: #{o['id']}" if ids.include?(o['id'])
    return "#{o['id']}: tipo desconhecido: #{o['tipo']}" unless TIPOS.include?(o['tipo'])

    faltam = INTEIROS.fetch(o['tipo']).reject { |campo| o[campo].is_a?(Integer) }
    return "#{o['id']}: falta #{faltam.join(', ')}" if faltam.any?

    erro = erro_semantico(o)
    return erro if erro
    return nil unless battle_map && errors[:base].empty?

    col, lin = self.class.celula_do_pe(o, battle_map.width, battle_map.height)
    return nil if col.div(LADO) == bc && lin.div(LADO) == bl

    "#{o['id']}: o pé (#{col},#{lin}) é do bloco #{col.div(LADO)},#{lin.div(LADO)}"
  end

  # o contrato semântico: o vocabulário de cada tipo, e nada da arte
  def erro_semantico(o)
    da_arte = DA_ARTE.select { |campo| o.key?(campo) }
    return "#{o['id']}: #{da_arte.join(', ')} é da arte, não do mundo" if da_arte.any?

    VOCABULARIO.fetch(o['tipo']).each do |campo, lista|
      return "#{o['id']}: #{campo} fora do vocabulário: #{o[campo].inspect}" unless lista.include?(o[campo])
    end
    case o['tipo']
    when 'recurso' then erro_do_recurso(o)
    when 'construcao' then erro_da_construcao(o)
    when 'lugar' then erro_do_lugar(o)
    when COLETAVEL then erro_do_coletavel(o)
    when 'arvore', 'pedra' then erro_do_colhido(o)
    when PECA then erro_da_peca(o)
    when BICHO then erro_do_bicho(o)
    end
  end

  def erro_do_recurso(o)
    ruins = %w[estoque regen].select { |k| o.key?(k) && !(o[k].is_a?(Numeric) && o[k] >= 0) }
    return "#{o['id']}: #{ruins.join(', ')} deve ser um número a partir de 0" if ruins.any?
    return nil if !o.key?('minerio') || MINERIOS.include?(o['minerio'])

    "#{o['id']}: minério fora do vocabulário: #{o['minerio'].inspect}"
  end

  def erro_da_construcao(o)
    fora = %w[colunas linhas].reject { |k| o[k].between?(1, LADO) }
    return "#{o['id']}: #{fora.join(', ')} deve ser de 1 a #{LADO}" if fora.any?
    return "#{o['id']}: bloqueia é true ou false" unless [true, false].include?(o['bloqueia'])
    return nil if !o.key?('frente') || FRENTES.include?(o['frente'])

    "#{o['id']}: frente fora do vocabulário: #{o['frente'].inspect}"
  end

  # o colhido (o arbusto sem fibra, sem fruta) diz desde quando e até quando, em minutos de jogo
  def erro_do_coletavel(o)
    if o['coletavel'] == 'arma_no_chao'
      return "#{o['id']}: item fora do catálogo" unless o['item'].is_a?(String) && Item.exists?(api_index: o['item'])
    end
    ruins = %w[colhido_em volta_em].select { |k| o.key?(k) && !(o[k].is_a?(Integer) && o[k] >= 0) }
    "#{o['id']}: #{ruins.join(', ')} deve ser um minuto inteiro a partir de 0" if ruins.any?
  end

  # a árvore cortada e a pedra quebrada com ferramenta (DD-186) ficam colhidas como o arbusto: desde quando e até quando
  def erro_do_colhido(o)
    ruins = %w[colhido_em volta_em].select { |k| o.key?(k) && !(o[k].is_a?(Integer) && o[k] >= 0) }
    "#{o['id']}: #{ruins.join(', ')} deve ser um minuto inteiro a partir de 0" if ruins.any?
  end

  def erro_do_bicho(o)
    ruins = %w[col lin casa_col casa_lin pv pv_max fugiu_em].select { |k| o.key?(k) && !(o[k].is_a?(Integer) && o[k] >= 0) }
    return "#{o['id']}: #{ruins.join(', ')} deve ser um inteiro a partir de 0" if ruins.any?
    return "#{o['id']}: a casa fica fora do mapa" if battle_map &&
      (!o['casa_col'].between?(0, battle_map.width - 1) || !o['casa_lin'].between?(0, battle_map.height - 1))
    return "#{o['id']}: vivo precisa de PV" if o['estado'] == 'vivo' && o['pv'].zero?
    return "#{o['id']}: abatido tem PV 0" if o['estado'] == 'abatido' && o['pv'].positive?

    # o líder da onda (R5) tem mais PV que a espécie: o máximo dele vem em `pv_max`
    maximo = o['pv_max'] || Sobreviventes::Caca.especie(o['especie']).fetch('pv')
    "#{o['id']}: PV acima do máximo" if o['pv'] > maximo
  end

  def erro_da_peca(o)
    ruins = INTEIROS_DA_PECA.select { |k| o.key?(k) && !(o[k].is_a?(Integer) && o[k] >= 0) }
    return "#{o['id']}: #{ruins.join(', ')} deve ser um inteiro a partir de 0" if ruins.any?

    ruins = BOOLEANOS_DA_PECA.select { |k| o.key?(k) && ![true, false].include?(o[k]) }
    return "#{o['id']}: #{ruins.join(', ')} é true ou false" if ruins.any?

    "#{o['id']}: o rumo é u ou v" if o.key?('rumo') && !RUMOS_DA_PECA.include?(o['rumo'])
  end

  def erro_do_lugar(o)
    return nil if o['nome'].is_a?(String) && o['nome'].size.between?(1, 120)

    "#{o['id']}: o nome do lugar é um texto de 1 a 120 letras"
  end
end
