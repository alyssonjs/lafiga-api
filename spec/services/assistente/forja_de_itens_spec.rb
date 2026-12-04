# frozen_string_literal: true

require 'rails_helper'

# A forja de itens do ZaraGod (06/12/2026): a proposta passa pelo `ValidaItem`, o `ConfirmaItem` grava no compêndio e
# um parâmetro novo (`ParametroDeItem`) vira um kind canônico para as próximas criações.
RSpec.describe Assistente::ConfirmaItem do
  let(:mestre) { create(:user) }
  let!(:adaga) do
    Item.create!(api_index: 'adaga', name: 'Adaga', kind: 'weapon', category: 'simple', value_gp: 2, weight_kg: 0.5,
                 props: { 'damage_die' => '1d4', 'finesse' => true, 'aliases' => ['dagger'] })
  end

  def magica(efeitos)
    { 'tipo' => 'magico', 'magico' => { 'nome' => 'Presa da Névoa', 'raridade' => 'raro', 'categoria' => 'weapon',
                                        'sub_categoria' => 'adaga', 'descricao' => 'Uma adaga fria.',
                                        'efeitos' => efeitos } }
  end

  it 'grava o item mágico com a base resolvida e os números normalizados' do
    item = described_class.call(user: mestre, proposta: magica([{ 'kind' => 'attack_bonus', 'value' => '+1' }]))
    gravado = MagicItem.find(item[:id])
    expect(gravado.sub_category).to eq('dagger')
    expect(gravado.source).to eq('ZaraGod')
    expect(gravado.effects.first).to include('kind' => 'attack_bonus', 'value' => 1)
  end

  it 'recusa o kind desconhecido e aceita depois que vira parâmetro canônico' do
    efeito = [{ 'kind' => 'drena_vida', 'dice' => '1d6' }]
    expect(Assistente::ValidaItem.call(magica(efeito))[:erros].join).to match(/kind desconhecido/)

    ParametroDeItem.create!(chave: 'drena_vida', nome: 'Drenar vida', campos: %w[dice],
                            descricao: 'Ao acertar, o portador recupera PV iguais ao dado.')
    validacao = Assistente::ValidaItem.call(magica(efeito))
    expect(validacao[:erros]).to be_empty
    expect(validacao[:resolvida][:magico][:efeitos].first).to include('kind' => 'drena_vida', 'name' => 'Drenar vida')
    expect(ParametroDeItem.efeito_conhecido?('drena_vida')).to be(true)
    expect(ParametroDeItem.new(chave: 'ac_bonus', nome: 'x', descricao: 'x' * 30)).not_to be_valid
  end

  it 'cria o item comum herdando as props da base' do
    proposta = { 'tipo' => 'comum', 'comum' => { 'nome' => 'Adaga Serrilhada', 'base' => 'adaga',
                                                 'descricao' => 'Lâmina com dentes.', 'props' => { 'damage_die' => '1d6' } } }
    item = described_class.call(user: mestre, proposta: proposta)
    gravado = Item.find(item[:id])
    expect(gravado.kind).to eq('weapon')
    expect(gravado.props).to include('damage_die' => '1d6', 'finesse' => true)
    expect(gravado.props).not_to have_key('aliases')
  end
end
