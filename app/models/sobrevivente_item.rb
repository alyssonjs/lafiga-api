# frozen_string_literal: true

# Uma linha do inventário do sobrevivente (L1.10, `sobrevivencia.md` §12): o item do catálogo e a quantidade.
class SobreviventeItem < ApplicationRecord
  # "itens", não "items": um irregular no inflector mudaria a tabela `items` do catálogo
  self.table_name = 'sobrevivente_itens'

  belongs_to :sobrevivente
  belongs_to :item

  validates :item_id, uniqueness: { scope: :sobrevivente_id }
  validates :quantidade, numericality: { only_integer: true, greater_than: 0 }

  # gramas inteiros a partir do decimal (BigDecimal × 1000); o item sem peso pesa 0
  def peso_g
    ((item.weight_kg || 0) * 1000).round.to_i * quantidade
  end

  def para_api
    linha = { item_id: item_id, api_index: item.api_index, nome: item.name, quantidade: quantidade, peso_g: peso_g,
              equip_slot: EquipmentRules.equip_slot(self) }
    # `resto_min`: os minutos de jogo que sobram da tocha já usada (DD-186); só aparece quando há
    linha[:resto_min] = resto_min if resto_min
    # `validades`: `[[n, ate_min], ...]` do que estraga, do mais velho ao mais novo; só aparece quando há
    linha[:validades] = validades if validades.present?
    linha
  end
end
