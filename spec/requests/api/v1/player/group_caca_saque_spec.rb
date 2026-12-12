# frozen_string_literal: true

require 'rails_helper'

# O saque e o XP do combate por turnos do jogo (RC-33): olhar = levar, o selo trava a repetição, o XP só na ficha do jogador.
RSpec.describe 'Api::V1::Player::GroupCacaController — saque e vitória', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 19, 12) }
  let(:dono) { create(:user) }
  let(:base) { "/api/v1/player/servidores/#{@servidor.id}/vila/caca" }

  before do
    travel_to(inicio) do
      @servidor, = Servidores::Cria.call(user: dono, semente: 7)
      post "/api/v1/player/servidores/#{@servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
      @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono)
      Sobreviventes::CatalogoDaColeta.semeia!
    end
  end

  def pede(caminho, corpo)
    travel_to(inicio + 1.second) do
      post "#{base}/#{caminho}", params: corpo, headers: bearer_headers_for(dono), as: :json
    end
    response.parsed_body
  end

  it 'olhar mostra o que se leva; levar põe na mochila uma vez só' do
    # 1d100 = 1 (toda chance passa) e a quantidade no mínimo: o lobo dá tudo, uma unidade de cada
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(1)
    cadaver = { encontro: 'e1', criatura_id: 'lobo-1', especie: 'lobo' }
    olhado = pede('saque', cadaver)
    expect(response).to have_http_status(:ok)
    esperado = { 'pele-de-lobo' => 1, 'carne-crua' => 1, 'presa-de-lobo' => 1, 'tufo-de-pelo' => 1 }
    expect(olhado['saque']).to include('itens' => esperado, 'levados' => [], 'levado' => false)

    levado = pede('levar', cadaver)
    expect(response).to have_http_status(:created)
    expect(levado['saque']).to include('itens' => esperado, 'levado' => true)
    expect(levado['inventario']['itens'].to_h { |i| [i['api_index'], i['quantidade']] }).to eq(esperado)
    expect(Dados::Rolagem.find_by!(chave: "saque:sob-#{@sobrevivente.id}:e1:lobo-1").selo_confere?).to be(true)

    expect(pede('levar', cadaver)['errors']).to eq('o saque já foi levado')
    expect(response).to have_http_status(:unprocessable_entity)
    expect(pede('saque', cadaver)['saque']).to include('levado' => true, 'itens' => esperado)
  end

  it 'pega um item só; o mesmo item não sai duas vezes; depois leva o resto' do
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_return(1)
    cadaver = { encontro: 'e5', criatura_id: 'lobo-2', especie: 'lobo' }
    um = pede('levar', cadaver.merge(api_index: 'pele-de-lobo'))
    expect(response).to have_http_status(:created)
    expect(um['saque']).to include('levados' => ['pele-de-lobo'], 'levado' => false)
    expect(um['inventario']['itens'].to_h { |i| [i['api_index'], i['quantidade']] }).to eq('pele-de-lobo' => 1)

    expect(pede('levar', cadaver.merge(api_index: 'pele-de-lobo'))['errors']).to eq('este item já foi levado')
    expect(pede('levar', cadaver.merge(api_index: 'olho-de-aranha'))['errors']).to eq('item fora do saque')
    expect(pede('saque', cadaver)['saque']).to include('levados' => ['pele-de-lobo'], 'levado' => false)

    resto = pede('levar', cadaver)
    expect(resto['saque']).to include('levado' => true)
    expect(resto['saque']['levados']).to match_array(%w[pele-de-lobo carne-crua presa-de-lobo tufo-de-pelo])
    expect(resto['inventario']['itens'].sum { |i| i['quantidade'] }).to eq(4)
  end

  it 'o dado alto: só as linhas certas, na quantidade máxima; espécie fora da tabela recusa' do
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d) { |_fonte, lados| lados }
    corpo = pede('saque', { encontro: 'e2', criatura_id: 'aranha-1', especie: 'aranha' })
    expect(corpo['saque']['itens']).to eq('seda-de-aranha' => 3)
    pede('saque', { encontro: 'e2', criatura_id: 'x', especie: 'dragao' })
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'o XP da vitória vai à ficha do jogador, uma vez por encontro; a ficha de outro não' do
    ficha = create(:sheet, character: create(:character, user: dono), experience_points: 100)
    alheia = create(:sheet, character: create(:character), experience_points: 0)
    mortas = [{ id: 'lobo-1', especie: 'lobo' }, { id: 'aranha-1', especie: 'aranha' }]

    corpo = pede('vitoria', { encontro: 'e3', mortas: mortas, sheet_id: ficha.id })
    expect(response).to have_http_status(:created)
    expect(corpo['vitoria']).to eq('xp' => 250, 'sheet_id' => ficha.id, 'experience_points' => 350)
    expect(ficha.reload.experience_points).to eq(350)

    expect(pede('vitoria', { encontro: 'e3', mortas: mortas, sheet_id: ficha.id })['errors'])
      .to eq('o XP desta vitória já foi dado')
    pede('vitoria', { encontro: 'e4', mortas: mortas, sheet_id: alheia.id })
    expect(response).to have_http_status(:not_found)
    expect(alheia.reload.experience_points).to eq(0)
  end
end
