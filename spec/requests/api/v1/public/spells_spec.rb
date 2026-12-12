require 'rails_helper'

RSpec.describe 'Api::V1::Public::Spells', type: :request do
  let!(:spell) do
    Spell.create!(api_index: 'test-fireball', name: 'Bola De Fogo', level: 3, school: 'Evocation', range: '45 metros',
                  components: 'V, S, M', ritual: false, duration: 'Instantanea', concentration: false,
                  casting_time: '1 acao', desc: 'x' * 300, higher_level: 'Mais dano')
  end

  it 'view=lista devolve o slim sem combat_data, datas e short_desc' do
    get '/api/v1/public/spells', params: { view: 'lista' }
    expect(response).to have_http_status(:ok)
    row = JSON.parse(response.body)['spells'].find { |s| s['id'] == spell.id }
    expect(row.keys).not_to include('combat_data', 'created_at', 'updated_at', 'short_desc', 'view')
    expect(row['desc'].length).to be <= 201
    expect(row['description_truncated']).to be(true)
    expect(row['higher_level']).to be_nil
  end

  it 'sem view mantém o slim de antes' do
    get '/api/v1/public/spells'
    row = JSON.parse(response.body)['spells'].find { |s| s['id'] == spell.id }
    expect(row).to include('short_desc', 'created_at', 'view' => 'slim')
  end
end
