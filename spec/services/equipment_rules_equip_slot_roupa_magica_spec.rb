# frozen_string_literal: true

require 'rails_helper'

# Roupa mágica (03/11): o editor de item mágico declara a roupa completa por
# `sub_category: 'clothing'`, e a linha da ficha veste na casa de roupa.
RSpec.describe 'EquipmentRules.equip_slot — roupa mágica' do
  let!(:espelho) do
    Item.create!(api_index: 'traje-spec', name: 'Mortalha do Errante', kind: 'magic_item')
  end

  def linha(sub, magical: true)
    OpenStruct.new(item: espelho, item_index: espelho.api_index, item_id: espelho.id,
                   props_json: magical ? { 'magical' => true } : {},
                   magic_twin_sub_category: sub)
  end

  it 'a sub `clothing` do item mágico veste na casa de roupa, mesmo sem "roupa" no nome' do
    expect(EquipmentRules.equip_slot(linha('clothing'))).to eq('clothing')
  end

  it 'outra sub, ou linha não mágica, não ganha a casa de roupa' do
    expect(EquipmentRules.equip_slot(linha('tome'))).to be_nil
    expect(EquipmentRules.equip_slot(linha('clothing', magical: false))).to be_nil
  end
end
