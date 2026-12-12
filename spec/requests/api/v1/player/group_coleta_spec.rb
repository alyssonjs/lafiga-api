# frozen_string_literal: true

require 'rails_helper'

# A coleta manual e o crafting pessoal pela API (L1.12). O critério do roadmap pelo caminho do jogo: duas contas veem o
# mesmo graveto sumir do bloco (e ele volta pela agenda); pedra + pedra → lasca → lança, em segundos reais; a carga.
RSpec.describe 'Api::V1::Player::GroupColetaController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:dono)     { create(:user) }
  let(:jogador)  { create(:user) }
  let(:jogadora) { create(:user) }
  let(:estranho) { create(:user) }
  let(:group)    { create(:group, dm_user: dono) }
  let!(:pc)      { create(:character, user: jogador, group: group) }
  let!(:pc2)     { create(:character, user: jogadora, group: group) }
  # o meio-dia do dia 1, no fator 40: 1 min de jogo = 1,5 s real
  let(:inicio)   { Time.utc(2026, 10, 9, 12) }
  let!(:mundo)   { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40) }
  let(:vila)     { create(:vila, group: group) }
  let(:mapa)     { create(:battle_map, :vila, group: group) }
  let!(:bloco)   { create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0) }
  let(:base)     { "/api/v1/player/groups/#{group.id}/vila/coleta" }

  def pede(verbo, caminho, user, corpo = nil, real: inicio + 10.seconds, **soltas)
    corpo ||= soltas.presence
    travel_to(real) { send(verbo, caminho, params: corpo, headers: bearer_headers_for(user), as: :json) }
    response.parsed_body
  end

  def entra!(user, nome)
    create(:vila_participante, vila: vila, user: user)
    create(:sobrevivente, vila: vila, user: user, nome: nome)
  end

  def objetos_vistos_por(user)
    get "/api/v1/player/battle_maps/#{mapa.id}/blocos", params: { bc: 0, bl: 0 }, headers: bearer_headers_for(user)
    b = response.parsed_body['blocos'].find { |x| x['bc'].zero? && x['bl'].zero? }
    [b['versao'], b['objetos'].map { |o| o['id'] }]
  end

  it 'quem não é do grupo recebe 404; quem não entrou na vila, 403; sem sobrevivente, 422; o mapa de outro grupo, 404' do
    pede(:get, base, estranho)
    expect(response).to have_http_status(:not_found)
    pede(:get, base, jogador)
    expect(response).to have_http_status(:forbidden)
    create(:vila_participante, vila: vila, user: jogador)
    expect(pede(:get, base, jogador)['errors']).to include('sobrevivente')
    expect(response).to have_http_status(:unprocessable_entity)

    create(:sobrevivente, vila: vila, user: jogador)
    outro = create(:battle_map, :vila, group: create(:group))
    pede(:post, "#{base}/coletar", jogador, battle_map_id: outro.id, bc: 0, bl: 0, objeto_id: 'x')
    expect(response).to have_http_status(:not_found)
  end

  context 'com dois sobreviventes' do
    let!(:ana)   { entra!(jogador, 'Ana') }
    let!(:bruno) { entra!(jogadora, 'Bruno') }

    it 'cavar: sem pá 422 ("precisa de pá"); com ela, o chão de terra dá terra e a resposta traz o teste e o inventário' do
      grades = bloco.terreno.deep_dup
      bytes = Base64.strict_decode64(grades['grades']['chao']).bytes
      [[3, 4], [4, 4], [3, 5], [4, 5]].each { |c, l| bytes[l * (bloco.colunas + 1) + c] = MapaBloco::CHAO.index('terra') }
      grades['grades']['chao'] = Base64.strict_encode64(bytes.pack('C*'))
      bloco.update!(terreno: grades)

      expect(pede(:post, "#{base}/cavar", jogador, battle_map_id: mapa.id, col: 3, lin: 4)['errors']).to eq('precisa de pá')
      expect(response).to have_http_status(:unprocessable_entity)

      pede(:post, "#{base}/dar", jogador, api_index: 'pa-de-pedra', quantidade: 1)
      corpo = pede(:post, "#{base}/cavar", jogador, battle_map_id: mapa.id, col: 3, lin: 4)
      expect(response).to have_http_status(:ok)
      expect(corpo['cava']).to include('col' => 3, 'lin' => 4, 'chao' => 'terra')
      expect(corpo['cava']['teste']).to include('cd' => 10, 'ferramenta' => 'pa-de-pedra')
      expect(corpo['inventario']['itens'].map { |i| i['api_index'] }).to include('pa-de-pedra', 'terra')
    end

    it 'lê as receitas sem oficina (o que falta de cada), o inventário com a carga e o segurar' do
      corpo = pede(:get, base, jogador)
      expect(response).to have_http_status(:ok)
      expect(corpo['coleta']['receitas'].size).to eq(29)
      lasca = corpo['coleta']['receitas'].find { |r| r['item'] == 'lasca-de-pedra' }
      expect(lasca).to include('nome' => 'Lasca de pedra', 'tempo_s' => 10, 'minutos' => 7, 'entra' => { 'pedra' => 2 },
                               'pode' => false, 'falta' => { 'pedra' => 2 })
      expect(corpo['coleta']).to include('fabricando' => nil, 'segurar_s' => 2, 'gole_ml' => 500)
      expect(corpo['inventario']).to eq('itens' => [], 'peso_g' => 0, 'carga_max_g' => 105_000)
    end

    it 'duas contas veem o mesmo graveto sumir do bloco, e ele volta pela agenda' do
      galhos = pede(:post, "#{base}/por", jogador, battle_map_id: mapa.id, col: 3, lin: 4, coletavel: 'galhos_no_chao')
      expect(response).to have_http_status(:created)
      id = galhos['objeto']['id']
      expect(objetos_vistos_por(jogador)).to eq([2, [id]])
      expect(objetos_vistos_por(jogadora)).to eq([2, [id]])

      expect { pede(:post, "#{base}/coletar", jogador, battle_map_id: mapa.id, bc: 0, bl: 0, objeto_id: id) }
        .to have_broadcasted_to(MapChannel.stream_name(mapa))
        .with(hash_including(event: 'bloco_mudou', payload: { bc: 0, bl: 0, versao: 3 })).once
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['coleta']).to include('ganhou' => { 'graveto' => 3 }, 'volta_em' => 726 + 1440)
      expect(response.parsed_body['inventario']['itens'].map { |i| i.slice('api_index', 'quantidade') })
        .to eq([{ 'api_index' => 'graveto', 'quantidade' => 3 }])

      expect(objetos_vistos_por(jogador)).to eq([3, []])
      expect(objetos_vistos_por(jogadora)).to eq([3, []])
      expect(pede(:post, "#{base}/coletar", jogadora, battle_map_id: mapa.id, bc: 0, bl: 0, objeto_id: id)['errors'])
        .to eq('não há o que coletar aqui')
      expect(response).to have_http_status(:unprocessable_entity)

      # 1 dia de jogo = 36 min reais: a leitura seguinte alcança a agenda e os galhos voltam, para as duas contas
      pede(:get, base, jogadora, real: inicio + 37.minutes)
      expect(objetos_vistos_por(jogador)).to eq([4, [id]])
      expect(objetos_vistos_por(jogadora)).to eq([4, [id]])
      expect(pede(:post, "#{base}/coletar", jogadora, { battle_map_id: mapa.id, bc: 0, bl: 0, objeto_id: id },
                  real: inicio + 37.minutes)['coleta']['ganhou']).to eq('graveto' => 3)
    end

    it 'pedra + pedra → lasca → lança, em segundos reais, uma fabricação por vez' do
      { 'pedra' => 2, 'graveto' => 1, 'fibra' => 1 }.each do |api, n|
        pede(:post, "#{base}/dar", jogador, api_index: api, quantidade: n)
      end

      corpo = pede(:post, "#{base}/fabricar", jogador, receita: 'lasca-de-pedra')
      expect(response).to have_http_status(:created)
      expect(corpo['fabricacao']).to eq('receita' => 'lasca-de-pedra', 'gastou' => { 'pedra' => 2 }, 'desde' => 726,
                                        'pronto_em' => 733)
      expect(pede(:post, "#{base}/fabricar", jogador, receita: 'corda-de-fibra')['errors']).to eq('já está fabricando')
      expect(pede(:get, base, jogador, real: inicio + 15.seconds)['coleta']['fabricando']).to include('pronto_em' => 733)

      # o minuto 733 é 19,5 s reais depois do início
      lido = pede(:get, base, jogador, real: inicio + 20.seconds)
      expect(lido['coleta']['fabricando']).to be_nil
      expect(lido['inventario']['itens'].map { |i| i['api_index'] }).to include('lasca-de-pedra')

      pede(:post, "#{base}/fabricar", jogador, { receita: 'lanca-de-pedra' }, real: inicio + 20.seconds)
      expect(response).to have_http_status(:created)
      itens = pede(:get, base, jogador, real: inicio + 45.seconds)['inventario']['itens']
      expect(itens.map { |i| i.slice('api_index', 'quantidade', 'peso_g') })
        .to eq([{ 'api_index' => 'lanca-de-pedra', 'quantidade' => 1, 'peso_g' => 1500 }])

      expect(pede(:post, "#{base}/fabricar", jogador, { receita: 'corda-de-fibra' }, real: inicio + 45.seconds)['errors'])
        .to eq('falta 5 fibra')
    end

    it 'acima da carga não se pega (422) e o graveto fica no bloco' do
      ana.update_column(:atributos, ana.atributos.merge('str' => 1)) # 7 kg
      pede(:post, "#{base}/dar", jogador, api_index: 'pedra', quantidade: 6)
      pedras = pede(:post, "#{base}/por", jogador, battle_map_id: mapa.id, col: 5, lin: 5, coletavel: 'pedras_soltas')
      expect(pede(:post, "#{base}/coletar", jogador, battle_map_id: mapa.id, bc: 0, bl: 0,
                                                     objeto_id: pedras['objeto']['id'])['errors']).to eq('acima da carga')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(objetos_vistos_por(jogadora).last).to eq([pedras['objeto']['id']])
    end

    it 'a água: beber no riacho e encher o cantil; o cantil cheio, bebido, volta a ser o vazio' do
      grades = bloco.terreno.deep_dup
      bytes = Base64.strict_decode64(grades['grades']['agua']).bytes
      bytes[4 * bloco.colunas + 3] = MapaBloco::VOCABULARIO_DAS_GRADES['agua'].index('riacho')
      grades['grades']['agua'] = Base64.strict_encode64(bytes.pack('C*'))
      bloco.update!(terreno: grades)

      corpo = pede(:post, "#{base}/agua", jogador, battle_map_id: mapa.id, col: 3, lin: 4, acao: 'beber')
      expect(corpo['agua']).to include('ml' => 500, 'agua_ml_hoje' => 500)
      expect(pede(:post, "#{base}/agua", jogador, battle_map_id: mapa.id, col: 0, lin: 0, acao: 'beber')['errors'])
        .to eq('não há água aqui')
      # a beira (DD-184): a água pintada sai até 2 células da grade; a 3, não
      expect(pede(:post, "#{base}/agua", jogador, battle_map_id: mapa.id, col: 5, lin: 6, acao: 'beber')['agua'])
        .to include('agua' => 'riacho', 'agua_ml_hoje' => 1000)
      expect(pede(:post, "#{base}/agua", jogador, battle_map_id: mapa.id, col: 3, lin: 7, acao: 'beber')['errors'])
        .to eq('não há água aqui')

      pede(:post, "#{base}/dar", jogador, api_index: 'cantil-de-casca', quantidade: 1)
      pede(:post, "#{base}/agua", jogador, battle_map_id: mapa.id, col: 3, lin: 4, acao: 'encher')
      cheio = Item.find_by(api_index: 'cantil-de-casca-cheio')
      bebeu = pede(:post, "/api/v1/player/groups/#{group.id}/vila/necessidades/beber", jogador, item_id: cheio.id)
      expect(bebeu['bebeu']).to eq('ml' => 1000)
      expect(Sobreviventes::Inventario.quantidades(ana)).to eq('cantil-de-casca' => 1)
    end

    it 'quem caiu não coleta nem fabrica' do
      ana.update!(pv: 0, caido_em: 700)
      pede(:post, "#{base}/fabricar", jogador, receita: 'lasca-de-pedra')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['errors']).to include('de pé')
    end
  end

  it 'o catálogo da coleta fica fora do catálogo público do VTT' do
    Sobreviventes::CatalogoDaColeta.semeia!
    Item.create!(api_index: 'ferro-da-coleta', name: 'Ferro', kind: 'material', category: 'ore')
    get '/api/v1/public/equipment_categories/materials'
    expect(response).to have_http_status(:ok)
    indices = response.parsed_body['equipment'].map { |e| e['index'] }
    expect(indices).to include('ferro-da-coleta')
    expect(indices).not_to include('graveto', 'pedra', 'fibra')
  end
end
