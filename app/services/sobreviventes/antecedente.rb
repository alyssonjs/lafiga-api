# frozen_string_literal: true

module Sobreviventes
  # O ANTECEDENTE na criação do sobrevivente (L1.10; DD-112, DD-116; `design/ui/README.md` §4). O texto do PHB 2014 vem de
  # `config/backgrounds_phb.yml` (o nome, as perícias, as ferramentas, a característica e os traços sugeridos); o que a
  # sobrevivência acrescenta mora em `config/mundo/antecedentes.json` (o bônus do 2024, a estrela, o item, a lembrança, os
  # efeitos). O front tem o espelho do bônus (`front-lafiga/src/jogo/regras/antecedente.ts`) e os dois passam pelos MESMOS
  # casos, `config/mundo/antecedentes_casos.json`.
  #
  # - **As perícias** (§4.1): as 2 do antecedente SOMAM às 2 livres entre as 6 da vila (`Sobrevivente::PERICIAS`); as de
  #   fora das 6 ficam guardadas ("usadas mais tarde").
  # - **O bônus de atributo** (§4.3, o PHB 2024): +2/+1 em 2 diferentes ou +1/+1/+1 em 3 diferentes, entre os 3 do
  #   antecedente do 2024; o antecedente que só existe no 2014 (`atributos_do_bonus` null) escolhe entre os 6. Teto 20.
  # - **O item inicial** (§4.2): 1 item útil (os ids de `coleta.json`) + 1 lembrança de 0 g; sem ouro.
  # - **A característica** (§4.4): só os `efeitos` listados valem na regra; o resto é dado.
  #
  # As contas puras recusam com `ArgumentError` (o `Cria` devolve a mensagem no 422).
  module Antecedente
    module_function

    CONFIG = JSON.parse(File.read(Rails.root.join('config/mundo/antecedentes.json'))).freeze
    PHB = YAML.load_file(Rails.root.join('config/backgrounds_phb.yml')).fetch('backgrounds').freeze
    ANTECEDENTES = CONFIG.fetch('antecedentes').freeze
    IDS = ANTECEDENTES.keys.freeze
    MODOS = CONFIG.fetch('bonus').fetch('modos').freeze
    TETO = CONFIG.fetch('bonus').fetch('teto')
    ITEM_PADRAO = CONFIG.fetch('item_padrao').freeze
    NUNCA_NO_INICIO = CONFIG.fetch('nunca_no_inicio').freeze
    LEMBRANCAS = CONFIG.fetch('lembrancas').index_by { |l| l.fetch('api_index') }.freeze
    # o nome da perícia (PT-BR, como o PHB a escreve) → o id de `config/skills.yml`
    PERICIA_POR_NOME = YAML.load_file(Rails.root.join('config/skills.yml')).fetch('skills')
                           .to_h { |s| [s.fetch('name'), s.fetch('id')] }.freeze
    VANTAGEM_NO_FORRAGEIO = 'vantagem_no_forrageio'
    ANDA_NA_MATA_FECHADA = 'anda_na_mata_fechada'

    def dados(id)
      ANTECEDENTES.fetch(id.to_s) { raise ArgumentError, "antecedente desconhecido: #{id.inspect}" }
    end

    def phb(id)
      PHB.fetch(id.to_s)
    end

    # os ids das 2 perícias do PHB
    def pericias(id)
      dados(id)
      phb(id).dig('starting_proficiencies', 'skills').map { |nome| PERICIA_POR_NOME.fetch(nome.to_s) }
    end

    def pericias_da_vila(id)
      pericias(id) & Sobrevivente::PERICIAS
    end

    def pericias_mais_tarde(id)
      pericias(id) - Sobrevivente::PERICIAS
    end

    # as ferramentas do PHB, como o livro as escreve ("Kit de herbalismo", "Instrumento musical (à escolha)")
    def ferramentas(id)
      dados(id)
      Array(phb(id).dig('starting_proficiencies', 'tools')).map(&:to_s)
    end

    # os 3 atributos do 2024, ou nil (o livro antigo: quaisquer)
    def atributos_do_bonus(id)
      dados(id)['atributos_do_bonus']
    end

    def efeito?(id, efeito)
      return false if id.blank?

      Array(dados(id)['efeitos']).include?(efeito)
    end

    def vantagem_no_forrageio?(id)
      efeito?(id, VANTAGEM_NO_FORRAGEIO)
    end

    # O BÔNUS: `{ atributo => +n }`. No 2-1, o 1º da lista leva +2 e o 2º, +1.
    def bonus(antecedente:, modo:, atributos:)
      valores = MODOS.fetch(modo.to_s) { raise ArgumentError, 'o bônus é 2-1 ou 1-1-1' }
      lista = Array(atributos).map(&:to_s)
      unless lista.size == valores.size && lista.uniq.size == lista.size
        raise ArgumentError, "o bônus #{modo} pede #{valores.size} atributos diferentes"
      end

      desconhecidos = lista - Sobrevivente::ATRIBUTOS
      raise ArgumentError, "atributo desconhecido: #{desconhecidos.join(', ')}" if desconhecidos.any?

      permitidos = atributos_do_bonus(antecedente)
      if permitidos && (lista - permitidos).any?
        raise ArgumentError, "o antecedente #{antecedente} só aumenta #{permitidos.join(', ')}"
      end

      lista.zip(valores).to_h
    end

    # A base mais o bônus; recusa o que passaria do teto. O valor que não é inteiro fica como está (a validação recusa).
    def aplica(base, bonus)
      bonus.each_with_object(base.dup) do |(atributo, n), out|
        next unless out[atributo].is_a?(Integer)

        out[atributo] += n
        raise ArgumentError, "o bônus passa de #{TETO} em #{atributo}" if out[atributo] > TETO
      end
    end

    # o que entra na bolsa: { api_index => n } (o item útil e a lembrança)
    def itens_iniciais(id)
      d = dados(id)
      util = d['item_util'].presence || ITEM_PADRAO
      proibidos = util.keys & NUNCA_NO_INICIO
      raise ArgumentError, "o item inicial fecha um passo do tutorial: #{proibidos.join(', ')}" if proibidos.any?

      d['lembranca'] ? util.merge(d['lembranca'] => 1) : util
    end

    # as lembranças na tabela `items` (o mesmo caminho do catálogo da coleta; idempotente)
    def garante_as_lembrancas!
      return if Item.where(api_index: LEMBRANCAS.keys).count == LEMBRANCAS.size

      Item.transaction { LEMBRANCAS.each_value { |dados| CatalogoDaColeta.semeia_o_item!(dados) } }
    end

    # O que a tela de criação oferece (o `GET vila/criacao`).
    def catalogo
      IDS.map { |id| para_api(id) }
    end

    def para_api(id)
      d = dados(id)
      livro = phb(id)
      lembranca = d['lembranca'] && LEMBRANCAS.fetch(d['lembranca'])
      {
        id: id, nome: livro.fetch('name'), bom_para_sobreviver: d['bom_para_sobreviver'] == true,
        pericias: pericias(id), pericias_da_vila: pericias_da_vila(id), pericias_mais_tarde: pericias_mais_tarde(id),
        ferramentas: ferramentas(id),
        caracteristica: { nome: livro.dig('feature', 'name').to_s, descricao: livro.dig('feature', 'desc').to_s.strip,
                          efeitos: Array(d['efeitos']) },
        tracos_sugeridos: {
          personalidade: opcoes(livro['personality_traits']), ideal: opcoes(livro['ideals']),
          vinculo: opcoes(livro['bonds']), defeito: opcoes(livro['flaws']),
        },
        item_util: (d['item_util'].presence || ITEM_PADRAO).map do |api, n|
          { api_index: api, nome: Coleta::ITENS.fetch(api).fetch('nome'), quantidade: n }
        end,
        lembranca: lembranca && { api_index: lembranca['api_index'], nome: lembranca['nome'], peso_g: lembranca['peso_g'] },
        bonus: { livre: atributos_do_bonus(id).nil?, atributos: atributos_do_bonus(id) || Sobrevivente::ATRIBUTOS },
      }
    end

    # as opções do PHB em texto (o ideal tem `desc` e os alinhamentos; a sobrevivência não tem alinhamento)
    def opcoes(bloco)
      Array(bloco && bloco['options']).map { |o| o.is_a?(Hash) ? o['desc'].to_s : o.to_s }
    end
  end
end
