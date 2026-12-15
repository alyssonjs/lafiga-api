# frozen_string_literal: true

require 'rails_helper'

# doc 28, MW5: as rotas do encontro (o combate compartilhado)
RSpec.describe 'Api::V1::Player::ServidorEncontros', type: :request do
  let(:dono) { create(:user) }
  let(:amiga) { create(:user) }
  let(:servidor) { Servidores::Cria.call(user: dono, semente: 3).first }
  let(:base) { "/api/v1/player/servidores/#{servidor.id}/encontros" }
  let(:estado) { { active: true, round: 1, currentTurnIndex: 0, turnOrder: [{ id: 'pc', type: 'pc', hp: 10 }] } }

  before { Servidores::Eventos::Armazem.limpa! }

  it 'abre (201, a semente e o evento combate), recusa o estranho (404) e o passo de quem não é anfitrião (403)' do
    servidor.participantes.create!(user: amiga)
    expect {
      post base, params: { battle_map_id: 1, estado: estado }, headers: bearer_headers_for(dono), as: :json
    }.to have_broadcasted_to("servidor_eventos_#{servidor.id}")
    expect(response).to have_http_status(:created)
    encontro = response.parsed_body['encontro']
    expect(encontro).to include('anfitriao' => dono.id, 'v' => 1, 'mapa' => 'mundo')

    post base, params: { estado: estado }, headers: bearer_headers_for(create(:user)), as: :json
    expect(response).to have_http_status(:not_found)

    post "#{base}/#{encontro['id']}/passo", params: { v: 1, dados: 0, estado: estado }, headers: bearer_headers_for(amiga), as: :json
    expect(response).to have_http_status(:forbidden)
    post "#{base}/#{encontro['id']}/passo", params: { v: 1, dados: 3, estado: estado }, headers: bearer_headers_for(dono), as: :json
    expect(response.parsed_body['encontro']).to include('v' => 2, 'dados' => 3)
  end

  # M-07 (o MW5b): a vez do herói convidado vai ao anfitrião pela intenção; o tipo e o tamanho são conferidos
  it 'a intenção do participante vai ao anfitrião (combate_intencao); a de tipo estranho ou grande demais é 422' do
    servidor.participantes.create!(user: amiga)
    post base, params: { estado: estado }, headers: bearer_headers_for(dono), as: :json
    id = response.parsed_body.dig('encontro', 'id')
    post "#{base}/#{id}/entra", headers: bearer_headers_for(amiga), as: :json
    expect {
      post "#{base}/#{id}/intencao", params: { intencao: { tipo: 'ataca', alvoId: 'lobo-1' } }, headers: bearer_headers_for(amiga), as: :json
    }.to have_broadcasted_to("servidor_eventos_#{servidor.id}").with { |msg|
      expect(msg.to_json).to include('combate_intencao', 'lobo-1')
    }
    expect(response).to have_http_status(:ok)

    post "#{base}/#{id}/intencao", params: { intencao: { tipo: 'teleporta' } }, headers: bearer_headers_for(amiga), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    post "#{base}/#{id}/intencao", params: { intencao: { tipo: 'entra', heroi: { nome: 'x' * 3000 } } }, headers: bearer_headers_for(amiga), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
  end
end
