# frozen_string_literal: true

require 'rails_helper'

# Vestir na vila: a unidade continua no inventário e a casa usa o vocabulário do SheetItem.
RSpec.describe 'equipamento do sobrevivente na vila', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:jogador) { create(:user) }
  let(:group) { create(:group, dm_user: create(:user)) }
  let!(:personagem) { create(:character, user: jogador, group: group) }
  let(:vila) { create(:vila, group: group) }
  let!(:participante) { create(:vila_participante, vila: vila, user: jogador) }
  let!(:sobrevivente) { create(:sobrevivente, vila: vila, user: jogador) }
  let(:base) { "/api/v1/player/groups/#{group.id}/vila/sobrevivente" }

  before { Sobreviventes::CatalogoDaColeta.semeia! }

  def pede(caminho, corpo)
    post caminho, params: corpo, headers: bearer_headers_for(jogador), as: :json
    response.parsed_body
  end

  it 'veste a lança na mão principal, mantém peso e quantidade, e tira pela rota' do
    Sobreviventes::Inventario.adiciona!(sobrevivente, 'lanca-de-pedra' => 1)
    peso = sobrevivente.peso_g

    corpo = pede("#{base}/vestir", api_index: 'lanca-de-pedra', casa: 'main_hand')
    expect(response).to have_http_status(:ok)
    expect(corpo['equipamento']).to eq([{ 'item_id' => Item.find_by!(api_index: 'lanca-de-pedra').id,
                                        'api_index' => 'lanca-de-pedra', 'casa' => 'main_hand', 'queima_ate' => nil }])
    expect(corpo['inventario']['itens'].first['quantidade']).to eq(1)
    expect(corpo['inventario']['peso_g']).to eq(peso)

    get base, headers: bearer_headers_for(jogador), as: :json
    expect(response.parsed_body['sobrevivente']['equipamento']).to eq(corpo['equipamento'])

    tirou = pede("#{base}/tirar", casa: 'main_hand')
    expect(response).to have_http_status(:ok)
    expect(tirou['equipamento']).to eq([])
    expect(tirou['inventario']['peso_g']).to eq(peso)
  end

  it 'a tocha vestida pela rota acende no minuto do mundo e tirar guarda o resto no inventário' do
    inicio = Time.utc(2026, 10, 9, 12)
    mundo = create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40)
    Sobreviventes::Inventario.adiciona!(sobrevivente, 'tocha-de-galho' => 1)

    # 15 s reais no fator 40 = 10 min de jogo
    travel_to(inicio + 15.seconds) do
      corpo = pede("#{base}/vestir", api_index: 'tocha-de-galho', casa: 'off_hand')
      expect(corpo['equipamento'].first).to include('casa' => 'off_hand', 'queima_ate' => 730 + 240)
      expect(mundo.eventos.find_by(tipo: 'tocha_apaga').minuto).to eq(970)
    end
    travel_to(inicio + 60.seconds) do # 40 min de jogo: sobram 970 - 760 = 210
      corpo = pede("#{base}/tirar", casa: 'off_hand')
      expect(corpo['equipamento']).to eq([])
      expect(corpo['inventario']['itens'].first).to include('api_index' => 'tocha-de-galho', 'resto_min' => 210)
    end
  end

  it 'recusa vestir sem possuir a peça e recusa casa incompatível' do
    expect(pede("#{base}/vestir", api_index: 'lanca-de-pedra', casa: 'main_hand')['errors']).to eq('o item não está na mochila')
    expect(response).to have_http_status(:unprocessable_entity)

    Sobreviventes::Inventario.adiciona!(sobrevivente, 'lanca-de-pedra' => 1)
    expect(pede("#{base}/vestir", api_index: 'lanca-de-pedra', casa: 'helmet')['errors']).to eq('esse item não cabe nessa casa')
    expect(response).to have_http_status(:unprocessable_entity)
    expect(sobrevivente.equipados.count).to eq(0)
  end

  it 'gastar uma pilha esvazia as casas excedentes; a morte deixa o item no corpo sem casa' do
    Sobreviventes::Inventario.adiciona!(sobrevivente, 'lanca-de-pedra' => 2)
    pede("#{base}/vestir", api_index: 'lanca-de-pedra', casa: 'main_hand')
    pede("#{base}/vestir", api_index: 'lanca-de-pedra', casa: 'off_hand')
    expect(sobrevivente.equipados.pluck(:casa)).to contain_exactly('main_hand', 'off_hand')

    Sobreviventes::Inventario.tira!(sobrevivente, 'lanca-de-pedra' => 1)
    expect(sobrevivente.equipados.pluck(:casa)).to eq(['main_hand'])
    Sobreviventes::Saude.morre!(sobrevivente, minuto: 100)
    expect(sobrevivente.equipados.count).to eq(0)
    expect(sobrevivente.itens.first.quantidade).to eq(1)
    expect(Sobreviventes::Saude.corpo?(sobrevivente)).to be(true)
  end
end
