# frozen_string_literal: true

require 'rails_helper'

# As oficinas pela API (R7, `roteiro-dos-dias.md` §13): a leitura, o depósito, a encomenda e o lote forçado fora da produção.
RSpec.describe 'Api::V1::Player::GroupOficinasController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 19, 12) }
  let(:dono) { create(:user) }
  let(:base) { "/api/v1/player/servidores/#{@servidor.id}/vila" }
  let(:moradores) do
    [{ 'id' => 'tome', 'estado' => 'morando', 'casa' => 0, 'cama' => 0 },
     { 'id' => 'ise', 'estado' => 'morando', 'casa' => 1, 'cama' => 1 },
     { 'id' => 'bruno', 'estado' => 'morando', 'casa' => 2, 'cama' => 2, 'peles' => 4 }]
  end

  before do
    travel_to(inicio) do
      @servidor, = Servidores::Cria.call(user: dono, semente: 7)
      post "/api/v1/player/servidores/#{@servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
      @mapa = @servidor.reload.mapa_em_blocos
      @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono)
      Sobreviventes::CatalogoDaColeta.semeia!
    end
    @mapa.garante_blocos!([[1, 1]])
  end

  def pede(caminho, corpo = {}, metodo: :post, depois: 1.second)
    travel_to(inicio + depois) do
      if metodo == :get
        get "#{base}/#{caminho}", headers: bearer_headers_for(dono), as: :json
      else
        post "#{base}/#{caminho}", params: corpo, headers: bearer_headers_for(dono), as: :json
      end
    end
    response.parsed_body
  end

  def vila_da_coluna!
    @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => { 'col' => 60, 'lin' => 60, 'casas' => [], 'marcos' => [], 'moradores' => moradores }))
    @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 60, 'lin' => 60, 'minuto' => 700 })
  end

  it 'sem a vila da coluna a leitura é nula e as ações dão 404' do
    expect(pede('oficinas', metodo: :get)).to include('oficinas' => nil)
    pede('oficinas/deposita', { itens: { lenha: 1 } })
    expect(response).to have_http_status(:not_found)
  end

  it 'o depósito: deixa o que está no inventário e retira de volta; sem o item, 422' do
    vila_da_coluna!
    Sobreviventes::Inventario.adiciona!(@sobrevivente, 'lenha' => 3)
    corpo = pede('oficinas/deposita', { itens: { lenha: 2 } })
    expect(response).to have_http_status(:ok), corpo.to_s
    expect(corpo['deposito']).to eq('lenha' => 2)
    expect(Sobreviventes::Inventario.quantidades(@sobrevivente.reload)).to eq('lenha' => 1)

    pede('oficinas/retira', { itens: { lenha: 5 } }, depois: 2.seconds)
    expect(response).to have_http_status(:unprocessable_entity)
    corpo = pede('oficinas/retira', { itens: { lenha: 2 } }, depois: 3.seconds)
    expect(corpo['deposito']).to eq({})
    expect(Sobreviventes::Inventario.quantidades(@sobrevivente.reload)).to eq('lenha' => 3)

    ver = pede('oficinas', metodo: :get, depois: 4.seconds)['oficinas']
    expect(ver['artesaos']).to include('tome' => include('oficina' => 'carpintaria', 'morador' => true, 'tem_oficina' => false))
    expect(ver['lote']).to include('comeca_min' => 360, 'duracao_min' => 480, 'cd' => 12)
  end

  it 'a encomenda do Tomé pede o lugar da obra dentro da vila; o lote forçado (dev) anda o dia' do
    vila_da_coluna!
    pede('oficinas/encomenda', { npc: 'tome', produto: 'casa_pequena' })
    expect(response).to have_http_status(:unprocessable_entity)
    pede('oficinas/encomenda', { npc: 'tome', produto: 'casa_pequena', col: 5, lin: 5 }, depois: 2.seconds)
    expect(response).to have_http_status(:unprocessable_entity)
    corpo = pede('oficinas/encomenda', { npc: 'tome', produto: 'casa_pequena', col: 66, lin: 66, rumo: 'u' }, depois: 3.seconds)
    expect(corpo['encomendas']).to include('tome' => include('produto' => 'casa_pequena', 'col' => 66))

    lote = pede('dev/oficinas/lote_ja', {}, depois: 4.seconds)
    expect(response).to have_http_status(:ok), lote.to_s
    expect(lote['comecou']['parados']).to include('tome' => 'sem_oficina')
  end
end
