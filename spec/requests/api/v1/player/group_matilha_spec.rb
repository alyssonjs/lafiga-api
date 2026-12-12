# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Api::V1::Player::GroupMatilhaController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  it 'solta três lobos fora da produção e o tique devolve a matilha' do
    travel_to(Time.utc(2026, 10, 19, 12)) do
      dono = create(:user)
      servidor, = Servidores::Cria.call(user: dono, semente: 7)
      post "/api/v1/player/servidores/#{servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
      mapa = servidor.mapa_em_blocos
      base = "/api/v1/player/servidores/#{servidor.id}/vila/matilha"
      post "#{base}/soltar", params: { battle_map_id: mapa.id, col: 10, lin: 10 },
                             headers: bearer_headers_for(dono), as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch('lobos').map { |l| l['id'] }).to eq((1..3).map { |n| "bicho-lobo-#{n}-#{mapa.id}" })
      expect(mapa.reload.recursos['toca']).to eq('col' => 10, 'lin' => 10)
      post "#{base}/tique", params: { battle_map_id: mapa.id }, headers: bearer_headers_for(dono), as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch('lobos')).to be_an(Array)
    end
  end

  it 'a rota onda (dev) força a onda da 1ª defesa e recusa sem a vila da coluna' do
    travel_to(Time.utc(2026, 10, 20, 12)) do
      dono = create(:user)
      servidor, = Servidores::Cria.call(user: dono, semente: 7)
      post "/api/v1/player/servidores/#{servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
      mapa = servidor.mapa_em_blocos
      url = "/api/v1/player/servidores/#{servidor.id}/vila/matilha/onda"
      post url, params: { battle_map_id: mapa.id }, headers: bearer_headers_for(dono), as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => { 'col' => 60, 'lin' => 60, 'casas' => [], 'moradores' => [] }))
      post url, params: { battle_map_id: mapa.id }, headers: bearer_headers_for(dono), as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch('defesa')).to include('estado' => 'em_curso')
      expect(response.parsed_body.fetch('onda').fetch('ids').size).to eq(2)
    end
  end
end
