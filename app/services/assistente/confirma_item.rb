# frozen_string_literal: true

module Assistente
  # O "Criar no compêndio" da forja (06/12/2026): revalida a proposta (`ValidaItem`) e grava o item MÁGICO
  # (`MagicItem`, fonte ZaraGod) ou o COMUM (`Item` do catálogo). Os parâmetros novos já foram gravados na forja.
  #
  #   Assistente::ConfirmaItem.call(user:, proposta:) # => { tipo: 'magico', id:, slug:, nome: } | { tipo: 'comum', id:, api_index:, nome: }
  class ConfirmaItem
    class Invalida < StandardError; end

    def self.call(user:, proposta:)
      new(user: user, proposta: proposta).call
    end

    def initialize(user:, proposta:)
      @user = user
      @proposta = proposta
    end

    def call
      validacao = ValidaItem.call(@proposta)
      raise Invalida, validacao[:erros].first(4).join(' ') if validacao[:erros].any?

      r = validacao[:resolvida]
      r[:tipo] == 'magico' ? cria_magico!(r[:magico]) : cria_comum!(r[:comum])
    end

    private

    def cria_magico!(m)
      item = MagicItem.create!(
        name: m[:nome], rarity: m[:raridade], category: m[:categoria], sub_category: m[:sub_categoria],
        is_wondrous: m[:maravilhoso], requires_attunement: m[:sintonizacao], attunement_note: m[:nota_de_sintonizacao],
        weight_kg: m[:peso_kg], value_gp: m[:valor_po], charges: m[:cargas], recharge: m[:recarga],
        cursed: m[:amaldicoado], curse_text: m[:maldicao], description: m[:descricao], effects: m[:efeitos],
        source: 'ZaraGod', tags: %w[magico zaragod]
      )
      { tipo: 'magico', id: item.id, slug: item.slug, nome: item.name }
    end

    def cria_comum!(c)
      item = Item.create!(
        api_index: c[:api_index], name: c[:nome], kind: c[:kind], category: c[:categoria], rarity: c[:raridade],
        value_gp: c[:valor_po], weight_kg: c[:peso_kg], description: c[:descricao], props: c[:props],
        source: 'ZaraGod', tags: %w[zaragod]
      )
      { tipo: 'comum', id: item.id, api_index: item.api_index, nome: item.name, kind: item.kind }
    end
  end
end
