# frozen_string_literal: true

# Uma unidade do inventário vestida numa casa do SheetItem.
class SobreviventeEquipado < ApplicationRecord
  belongs_to :sobrevivente
  belongs_to :item

  validates :casa, inclusion: { in: SheetItem::ALL_SLOTS }
  validates :casa, uniqueness: { scope: :sobrevivente_id }

  def para_api
    # `queima_ate`: o minuto do mundo em que a tocha acesa se apaga (nil nos outros itens)
    { item_id: item_id, api_index: item.api_index, casa: casa, queima_ate: queima_ate }
  end
end
