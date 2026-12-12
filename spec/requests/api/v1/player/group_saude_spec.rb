# frozen_string_literal: true

require 'rails_helper'

# A saúde pela API (L1.14): ler, estabilizar outro da vila, recolher um corpo, o descanso curto e, fora da produção, o
# dano e a cura à mão. Antes de agir, o controller alcança a agenda vencida (os testes e a volta que já deviam ter corrido).
RSpec.describe 'Api::V1::Player::GroupSaudeController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:dono)     { create(:user) }
  let(:jogador)  { create(:user) }
  let(:estranho) { create(:user) }
  let(:group)    { create(:group, dm_user: dono) }
  let!(:pc)      { create(:character, user: jogador, group: group) }
  let(:inicio)   { Time.utc(2026, 10, 9, 12) }
  let!(:mundo)   { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40) }
  let(:vila)     { create(:vila, group: group) }
  let!(:ana)     { entra!(jogador, 'Ana') }
  let!(:bruno)   { entra!(dono, 'Bruno', pericias: %w[medicine survival]) }
  let(:base)     { "/api/v1/player/groups/#{group.id}/vila/saude" }
  let(:graveto)  { Item.create!(api_index: 'graveto-api-saude', name: 'Graveto', kind: 'material') }

  let(:fila) { [] }
  before do
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      fila.empty? ? original.call(lados) : fila.shift
    end
  end

  def entra!(user, nome, **extra)
    create(:vila_participante, vila: vila, user: user)
    create(:sobrevivente, vila: vila, user: user, nome: nome, **extra)
  end

  # no instante real do minuto de jogo (minutos pares: 3 s a cada 2 min)
  def pede(verbo, caminho, user, corpo = nil, minuto: 800)
    travel_to(inicio + (((minuto - 720) * 3) / 2).seconds) do
      send(verbo, caminho, params: corpo, headers: bearer_headers_for(user), as: :json)
    end
    response.parsed_body
  end

  it 'lê a minha saúde e os corpos da vila' do
    corpo = pede(:get, base, jogador)
    expect(response).to have_http_status(:ok)
    expect(corpo['saude']).to include('sobrevivente_id' => ana.id, 'estado' => 'vivo', 'pv' => 8, 'pv_max' => 8,
                                      'corpo' => nil)
    expect(corpo['corpos']).to eq([])
  end

  it 'quem não é do grupo recebe 404; quem não entrou na vila, 403; sem sobrevivente ou sem relógio, 422' do
    pede(:get, base, estranho)
    expect(response).to have_http_status(:not_found)

    outro = create(:user)
    create(:character, user: outro, group: group)
    pede(:get, base, outro)
    expect(response).to have_http_status(:forbidden)

    create(:vila_participante, vila: vila, user: outro)
    expect(pede(:get, base, outro)['errors']).to include('sobrevivente')
    expect(response).to have_http_status(:unprocessable_entity)

    mundo.destroy!
    expect(pede(:get, base, jogador)['errors']).to include('relógio')
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'o critério do roadmap pela API: o dano derruba, os testes correm ao ler, morre, volta com +1 de exaustão e o corpo se recolhe' do
    ana.itens.create!(item: graveto, quantidade: 2)
    corpo = pede(:post, "#{base}/dano", jogador, { dano: 8 })
    expect(response).to have_http_status(:ok)
    expect(corpo['dano']).to include('desfecho' => 'cai')
    expect(corpo['saude']).to include('estado' => 'caido', 'caido_em' => 800)

    fila.push(2, 3, 4) # três falhas: 804, 808, 812
    corpo = pede(:get, base, jogador, minuto: 812)
    expect(corpo['saude']).to include('estado' => 'morto', 'morto_em' => 812)
    expect(corpo['corpos'].map { |c| [c['sobrevivente_id'], c['itens'].map { |i| i['quantidade'] }] }).to eq([[ana.id, [2]]])

    corpo = pede(:get, base, jogador, minuto: 832)
    expect(corpo['saude']).to include('estado' => 'vivo', 'pv' => 8, 'exaustao' => 1)
    expect(corpo['saude']['corpo']).to include('restam_min' => 30)

    corpo = pede(:post, "#{base}/recolher", dono, { sobrevivente_id: ana.id }, minuto: 834)
    expect(response).to have_http_status(:ok)
    expect(corpo['itens'].map { |i| i['nome'] }).to eq(['Graveto'])
    expect(corpo['meta']).to eq('total' => 1)
    expect(bruno.itens.pluck(:quantidade)).to eq([2])
    expect(pede(:get, base, jogador, minuto: 834)['corpos']).to eq([])
  end

  it 'estabiliza outro da vila pela Medicina; repetir no mesmo turno devolve a mesma rolagem' do
    pede(:post, "#{base}/dano", jogador, { dano: 8 })
    fila.push(9, 2) # 9 + 1 (SAB) + 2 (proficiente) = 12; o 1d4 dá 2 h
    corpo = pede(:post, "#{base}/estabilizar", dono, { sobrevivente_id: ana.id }, minuto: 802)
    expect(response).to have_http_status(:ok)
    expect(corpo['estabilizou']).to be(true)
    expect(corpo['rolagem']['detalhe']).to include('natural' => 9, 'sucesso' => true)
    expect(corpo['saude']).to include('estado' => 'estabilizado', 'estabilizado_em' => 802)

    de_novo = pede(:post, "#{base}/estabilizar", dono, { sobrevivente_id: ana.id }, minuto: 802)
    expect(de_novo['rolagem']['chave']).to eq(corpo['rolagem']['chave'])
  end

  it 'as recusas do estabilizar são 422 com a mensagem' do
    expect(pede(:post, "#{base}/estabilizar", dono, { sobrevivente_id: ana.id })['errors']).to include('não está caído')
    expect(response).to have_http_status(:unprocessable_entity)
    expect(pede(:post, "#{base}/estabilizar", dono, { sobrevivente_id: bruno.id })['errors']).to include('outro')
    expect(pede(:post, "#{base}/estabilizar", dono, { sobrevivente_id: create(:sobrevivente).id })['errors'])
      .to include('não é desta vila')
  end

  it 'o descanso curto gasta os dados de vida' do
    pede(:post, "#{base}/dano", jogador, { dano: 5 })
    fila.push(4)
    corpo = pede(:post, "#{base}/descanso_curto", jogador, { dados: 1 })
    expect(response).to have_http_status(:ok)
    expect(corpo['descanso_curto']).to eq('pv' => 7, 'dados_de_vida' => 0, 'curas' => [4])
    expect(corpo['rolagens'].first).to include('expressao' => '1d8', 'total' => 4)

    expect(pede(:post, "#{base}/descanso_curto", jogador, { dados: 1 })['errors']).to include('dado de vida')
    expect(response).to have_http_status(:unprocessable_entity)
    expect(pede(:post, "#{base}/descanso_curto", jogador, { dados: 'x' })['errors']).to include('inteiro')
  end

  it 'a cura à mão acorda o caído' do
    pede(:post, "#{base}/dano", jogador, { dano: 8 })
    corpo = pede(:post, "#{base}/cura", jogador, { cura: 3 })
    expect(corpo['cura']).to eq('pv' => 3, 'acorda' => true)
    expect(corpo['saude']).to include('estado' => 'vivo', 'pv' => 3)
  end

  it 'quem só passou pelo morre! ganha a volta ao chamar a API (a rede)' do
    Sobreviventes::Saude.morre!(ana, minuto: 800)
    pede(:get, base, jogador, minuto: 802)
    expect(mundo.eventos.where(tipo: 'retorno').pluck(:minuto)).to eq([820])
    expect(pede(:get, base, jogador, minuto: 820)['saude']).to include('estado' => 'vivo', 'exaustao' => 1)
  end
end
