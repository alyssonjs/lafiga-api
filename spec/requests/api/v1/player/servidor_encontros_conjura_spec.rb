# frozen_string_literal: true

require 'rails_helper'

# doc 56: POST .../encontros/:id/conjura — o anfitrião resolve a magia pelo núcleo das regras com a semente do encontro
RSpec.describe 'Api::V1::Player::ServidorEncontros#conjura', type: :request do
  let(:dono) { create(:user) }
  let(:amiga) { create(:user) }
  let(:servidor) { Servidores::Cria.call(user: dono, semente: 3).first }
  let(:base) { "/api/v1/player/servidores/#{servidor.id}/encontros" }
  let(:estado) do
    { active: true, round: 1, currentTurnIndex: 0,
      turnOrder: [{ id: 'pc', type: 'pc', hp: 30, maxHp: 30, ac: 12 }, { id: 'o1', type: 'npc', hp: 40, maxHp: 40, ac: 11 }] }
  end
  let(:mago) { { id: 'pc', pv: 30, pvMax: 30, ca: 12, mods: { int: 3, des: 2 }, prof: 3, atributoDeConjuracao: 'int' } }
  let(:ogro) { { id: 'o1', pv: 40, pvMax: 40, ca: 11, mods: { des: -1, con: 3 }, prof: 2 } }

  before { Servidores::Eventos::Armazem.limpa! }

  def abre!
    servidor.participantes.create!(user: amiga)
    post base, params: { battle_map_id: 1, estado: estado }, headers: bearer_headers_for(dono), as: :json
    response.parsed_body['encontro']
  end

  it 'o anfitrião conjura: a semente e o contador são os do encontro, o contador avança, o v não muda' do
    encontro = abre!
    entrada = { magia: 'fireball', circulo: 3, conjurador: mago, alvos: [ogro], ponto: { x: 0, y: 0 }, dados: { fila: [20] } }
    post "#{base}/#{encontro['id']}/conjura", params: { v: 1, entrada: entrada }, headers: bearer_headers_for(dono), as: :json

    expect(response).to have_http_status(:ok)
    corpo = response.parsed_body
    expect(corpo['resolucao']['dados']).to eq('inicio' => 0, 'usados' => 9) # a fila do cliente é ignorada
    expect(corpo['resolucao']['eventos'].map { |e| e['tipo'] }).to include('dano')
    expect(corpo['encontro']).to include('v' => 1, 'dados' => 9)

    # o passo seguinte não pode voltar os dados
    post "#{base}/#{encontro['id']}/passo", params: { v: 1, dados: 3, estado: estado }, headers: bearer_headers_for(dono), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'recusa quem não é anfitrião (403), o v velho (409) e o retrato que não bate com o estado guardado (422)' do
    encontro = abre!
    url = "#{base}/#{encontro['id']}/conjura"
    entrada = { magia: 'hex', circulo: 1, escolha: 'sab', conjurador: mago, alvos: [ogro] }

    post url, params: { v: 1, entrada: entrada }, headers: bearer_headers_for(amiga), as: :json
    expect(response).to have_http_status(:forbidden)

    post url, params: { v: 7, entrada: entrada }, headers: bearer_headers_for(dono), as: :json
    expect(response).to have_http_status(:conflict)

    post url, params: { v: 1, entrada: entrada.merge(alvos: [ogro.merge(pv: 5)]) }, headers: bearer_headers_for(dono), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['errors']).to include('PV diferente')

    post url, params: { v: 1, entrada: entrada.merge(alvos: [ogro.merge(id: 'intruso')]) }, headers: bearer_headers_for(dono), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
  end
end
