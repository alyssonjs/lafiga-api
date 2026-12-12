# frozen_string_literal: true

module Sobreviventes
  # O SAQUE e o XP do combate por turnos do jogo (RC-33; `config/mundo/saque.json`). Fora da produção por enquanto.
  #
  # O saque: os dados são do servidor, pela fonte HMAC com a chave do cadáver (`saque:sob-<id>:<encontro>:<criatura>`), então
  # olhar antes de levar mostra exatamente o que se leva. Levar grava a rolagem selada do cadáver (os itens) e um selo 1d1 por
  # item levado (`<chave>:item:<api_index>`, a trava: o mesmo item não se leva duas vezes); leva-se um item (`api_index`) ou o
  # que resta. A rolagem antiga, sem `parcial`, conta como toda levada (17/11, a mesa: pegar um ou todos). O XP: a soma do xp das espécies mortas vai à ficha escolhida, que
  # tem de ser do jogador; uma vez por encontro (o selo `vitoria:sob-<id>:<encontro>`). É a exceção à regra de só o mestre
  # mexer no XP, pedida pela mesa (17/11). Limite conhecido: o encontro e as mortas vêm do cliente.
  module SaqueDoCombate
    class Recusa < StandardError; end
    class FichaNaoAchada < StandardError; end

    TABELA = JSON.parse(File.read(Rails.root.join('config/mundo/saque.json'))).fetch('especies').freeze
    MAX_MORTAS = 20
    ID = /\A[\w.:-]{1,64}\z/.freeze

    module_function

    def olha(sobrevivente, encontro:, criatura_id:, especie:)
      chave = chave_do_saque(sobrevivente, id!(encontro, 'encontro'), id!(criatura_id, 'criatura'))
      gravada = Dados::Rolagem.find_by(chave: chave)
      return monta(criatura_id, especie, gravada.detalhe.fetch('itens'), levados_de(gravada, chave)) if gravada

      resultado = Dados::Expressao.parse(expressao(especie)).rola(Dados::Fonte::Hmac.new(chave))
      monta(criatura_id, especie, itens_de(especie, resultado), [])
    end

    # `api_index` nil: leva tudo o que resta; com ele, só aquele item
    def leva!(sobrevivente, encontro:, criatura_id:, especie:, api_index: nil)
      chave = chave_do_saque(sobrevivente, id!(encontro, 'encontro'), id!(criatura_id, 'criatura'))
      api_index = id!(api_index, 'item') unless api_index.nil?
      contexto = { 'sobrevivente_id' => sobrevivente.id }
      sobrevivente.with_lock do
        rolagem = Dados::Rola.call(expressao: expressao(especie), chave: chave, fonte: :hmac,
                                   detalhe: { 'parcial' => true }, contexto: contexto) do |resultado|
          { 'itens' => itens_de(especie, resultado), 'especie' => especie, 'criatura_id' => criatura_id }
        end
        itens = rolagem.detalhe.fetch('itens')
        levados = levados_de(rolagem, chave)
        alvo = escolhe!(itens, levados, api_index)
        alvo.each do |api|
          Dados::Rola.call(expressao: '1d1', chave: chave_do_item(chave, api), fonte: :hmac,
                           detalhe: { 'api_index' => api, 'quantidade' => itens.fetch(api) }, contexto: contexto)
        end
        Inventario.adiciona!(sobrevivente, alvo.index_with { |api| itens.fetch(api) })
        monta(criatura_id, especie, itens, levados + alvo)
      end
    end

    def vitoria!(sobrevivente, ator:, encontro:, mortas:, sheet_id:)
      encontro = id!(encontro, 'encontro')
      raise Recusa, "envie de 1 a #{MAX_MORTAS} mortas" unless mortas.is_a?(Array) && mortas.size.between?(1, MAX_MORTAS)

      ids = mortas.map { |m| id!(m['id'], 'criatura') }
      raise Recusa, 'criatura repetida' unless ids.uniq.size == ids.size

      xp = mortas.sum { |m| linha!(m['especie']).fetch('xp') }
      ficha = Sheet.joins(:character).where(characters: { user_id: ator.id }).find_by(id: sheet_id)
      raise FichaNaoAchada, 'ficha não encontrada' unless ficha

      chave = "vitoria:sob-#{sobrevivente.id}:#{encontro}"
      sobrevivente.with_lock do
        raise Recusa, 'o XP desta vitória já foi dado' if Dados::Rolagem.exists?(chave: chave)

        # o selo da vitória: o 1d1 só carrega o registro (o xp, a ficha e as mortas) e trava a repetição
        Dados::Rola.call(expressao: '1d1', chave: chave, fonte: :hmac,
                         detalhe: { 'xp' => xp, 'sheet_id' => ficha.id, 'mortas' => ids },
                         contexto: { 'sobrevivente_id' => sobrevivente.id })
        ficha.apply_xp_delta!(xp)
      end
      { 'xp' => xp, 'sheet_id' => ficha.id, 'experience_points' => ficha.experience_points }
    end

    # por linha: 1d100 (a chance) e 1d(ate−de+1) (a quantidade); a aranha usa os 10 grupos do limite
    def expressao(especie)
      linha!(especie).fetch('itens').flat_map { |l| ['1d100', "1d#{l['ate'] - l['de'] + 1}"] }.join('+')
    end

    def itens_de(especie, resultado)
      grupos = resultado.fetch('grupos')
      linha!(especie).fetch('itens').each_with_index.each_with_object({}) do |(l, i), itens|
        next unless grupos[2 * i]['rolagens'].first <= l['chance']

        itens[l['api_index']] = (itens[l['api_index']] || 0) + l['de'] + grupos[(2 * i) + 1]['rolagens'].first - 1
      end
    end

    def chave_do_saque(sobrevivente, encontro, criatura_id)
      "saque:sob-#{sobrevivente.id}:#{encontro}:#{criatura_id}"
    end

    def chave_do_item(chave, api_index)
      "#{chave}:item:#{api_index}"
    end

    # os itens já levados do cadáver: pelos selos de item; a rolagem antiga (sem `parcial`) foi levada inteira
    def levados_de(rolagem, chave)
      itens = rolagem.detalhe.fetch('itens').keys
      return itens unless rolagem.detalhe['parcial']

      selados = Dados::Rolagem.where(chave: itens.map { |api| chave_do_item(chave, api) }).pluck(:chave)
      itens.select { |api| selados.include?(chave_do_item(chave, api)) }
    end

    def escolhe!(itens, levados, api_index)
      if api_index
        raise Recusa, 'item fora do saque' unless itens.key?(api_index)
        raise Recusa, 'este item já foi levado' if levados.include?(api_index)

        return [api_index]
      end
      resto = itens.keys - levados
      raise Recusa, 'o saque já foi levado' if resto.empty?

      resto
    end

    # `levados`: os api_index já na mochila; `levado`: o cadáver vazio (todos levados)
    def monta(criatura_id, especie, itens, levados)
      { 'criatura_id' => criatura_id, 'especie' => especie, 'itens' => itens, 'levados' => levados,
        'levado' => (itens.keys - levados).empty? }
    end

    def linha!(especie)
      TABELA.fetch(especie.to_s) { raise Recusa, "espécie sem saque: #{especie}" }
    end

    def id!(valor, nome)
      texto = valor.to_s
      raise Recusa, "#{nome} inválido" unless texto.match?(ID)

      texto
    end
  end
end
