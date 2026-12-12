# frozen_string_literal: true

require 'rails_helper'

# O acampamento pela API (L1.13): a fogueira, o abrigo, a faixa térmica e o clima de dev. O critério do roadmap pelo
# caminho do jogo: pôr o kit, acender, aquecer na luz plena (a faixa sobe), chover forte → apaga.
RSpec.describe 'Api::V1::Player::GroupAcampamentoController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:dono)     { create(:user) }
  let(:jogador)  { create(:user) }
  let(:jogadora) { create(:user) }
  let(:terceiro) { create(:user) }
  let(:estranho) { create(:user) }
  let(:group)    { create(:group, dm_user: dono) }
  let!(:pcs)     { [jogador, jogadora, terceiro].map { |u| create(:character, user: u, group: group) } }
  # o 1º dia do outono, às 2h (a base FRIA), no fator 40: 1 min de jogo = 1,5 s real
  let(:m0)       { 345_720 }
  let(:inicio)   { Time.utc(2026, 10, 9, 12) }
  let!(:mundo)   { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: m0, fator: 40) }
  let(:vila)     { create(:vila, group: group) }
  let(:mapa)     { create(:battle_map, :vila, group: group) }
  let!(:bloco)   { create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0) }
  let(:base)     { "/api/v1/player/groups/#{group.id}/vila/acampamento" }

  # Os d20 da fonte `hmac` saem desta fila, na ordem; vazia, a fonte rola de verdade.
  let(:fila) { [] }
  before do
    Sobreviventes::CatalogoDaColeta.semeia!
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      fila.empty? ? original.call(lados) : fila.shift
    end
  end

  def pede(verbo, caminho, user, corpo = nil, real: inicio + 3.seconds, **soltas)
    corpo ||= soltas.presence
    travel_to(real) { send(verbo, caminho, params: corpo, headers: bearer_headers_for(user), as: :json) }
    response.parsed_body
  end

  def entra!(user, nome)
    create(:vila_participante, vila: vila, user: user)
    create(:sobrevivente, vila: vila, user: user, nome: nome)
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
    pede(:post, "#{base}/acender", jogador, battle_map_id: outro.id, col: 5, lin: 5)
    expect(response).to have_http_status(:not_found)
    pede(:post, "#{base}/acender", jogador, col: 5, lin: 5)
    expect(response).to have_http_status(:not_found)
  end

  context 'com sobreviventes' do
    let!(:ana)   { entra!(jogador, 'Ana') }
    let!(:bruno) { entra!(jogadora, 'Bruno') }

    it 'lê a faixa com cada parte, o clima, o aviso do pôr do sol e a tentativa' do
      corpo = pede(:get, base, jogador)
      expect(response).to have_http_status(:ok)
      expect(corpo['acampamento']).to include(
        'minuto' => m0 + 2, 'molhado' => false, 'ao_fogo' => false, 'posicao' => nil, 'abrigo' => nil, 'fogueiras' => [],
        'tentativa_min' => 7,
      )
      expect(corpo['acampamento']['faixa']).to eq(
        'faixa' => 'fria', 'base' => 'fria', 'correcao' => 0,
        'partes' => { 'fogueira' => 0, 'abrigo' => 0, 'cama' => 0, 'molhado' => 0, 'vento_forte' => 0 },
      )
      expect(corpo['acampamento']['clima']).to include('chuva' => 'nenhuma', 'vento_forte' => false)
      expect(corpo['acampamento']['aviso_do_por_do_sol']).to include('ativo' => false, 'por_do_sol_em' => m0 + 960,
                                                                     'faltam_min' => 958, 'aviso_min' => 60)
      expect(corpo['inventario']).to include('itens' => [])
    end

    it 'a armadilha de caça: colocar a arma (peça e estado no acampamento) e recolher devolve o item; sem peça é 422' do
      Sobreviventes::Inventario.adiciona!(ana, 'armadilha-de-caca' => 1)
      pede(:post, "#{base}/colocar", jogador, battle_map_id: mapa.id, col: 5, lin: 5, item: 'armadilha-de-caca')
      expect(response).to have_http_status(:created)
      corpo = pede(:post, "#{base}/recolher", jogador, battle_map_id: mapa.id, col: 5, lin: 5)
      expect(response).to have_http_status(:ok)
      expect(corpo['inventario']['itens'].map { |i| i['api_index'] }).to eq(['armadilha-de-caca'])
      expect(bloco.reload.objetos.select { |o| o['peca'] == 'armadilha_de_caca' }).to be_empty
      pede(:post, "#{base}/recolher", jogador, battle_map_id: mapa.id, col: 5, lin: 5)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'pôr o kit, acender, aquecer na luz plena (a faixa sobe), chover forte → apaga' do
      Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1)
      corpo = pede(:post, "#{base}/colocar", jogador, battle_map_id: mapa.id, col: 5, lin: 5, item: 'fogueira-montada')
      expect(response).to have_http_status(:created)
      expect(corpo['colocou']['peca']).to include('peca' => 'fogueira_apagada', 'acesa' => false, 'combustivel_min' => 180)
      expect(corpo['inventario']['itens']).to eq([])

      # a Ana se põe ao lado do fogo (dx 2, dy 1)
      corpo = pede(:post, "#{base}/posicao", jogador, battle_map_id: mapa.id, col: 7, lin: 6)
      expect(corpo['acampamento']['posicao']).to eq('battle_map_id' => mapa.id, 'col' => 7, 'lin' => 6)
      expect(corpo['acampamento']['fogueiras'].first).to include('acesa' => false, 'na_luz_plena' => true, 'dx' => 2, 'dy' => 1)

      # sem a lasca (DD-114), 422 e o dado nem rola; ela é ferramenta: não se gasta
      expect(pede(:post, "#{base}/acender", jogador, battle_map_id: mapa.id, col: 5, lin: 5, real: inicio + 5.seconds)['errors'])
        .to eq('falta a lasca de pedra no inventário para acender')
      expect(response).to have_http_status(:unprocessable_entity)
      Sobreviventes::Inventario.adiciona!(ana, 'lasca-de-pedra' => 1)

      fila.push(15)
      corpo = pede(:post, "#{base}/acender", jogador, battle_map_id: mapa.id, col: 5, lin: 5, real: inicio + 6.seconds)
      expect(response).to have_http_status(:ok)
      expect(corpo['acender']).to include('acendeu' => true)
      expect(corpo['inventario']['itens'].pluck('api_index')).to eq(['lasca-de-pedra'])
      expect(corpo['acender']['teste']).to include('natural' => 15, 'total' => 18, 'cd' => 10, 'molhada' => false)
      expect(corpo['acampamento']['faixa']).to include('base' => 'fria', 'faixa' => 'fresca', 'correcao' => 1)
      expect(corpo['acampamento']).to include('ao_fogo' => true)
      expect(corpo['acampamento']['aviso_do_por_do_sol']).to include('fogo_dura_min' => 180)

      # o Bruno, longe, segue na FRIA; a Ana vê a mesma fogueira no bloco
      longe = pede(:post, "#{base}/posicao", jogadora, battle_map_id: mapa.id, col: 30, lin: 30, real: inicio + 7.seconds)
      expect(longe['acampamento']['faixa']).to include('faixa' => 'fria')

      # a chuva forte (a rota de dev) apaga a fogueira sem coifa e molha a Ana
      corpo = pede(:post, "#{base}/clima", jogador, chuva: 'forte', duracao_min: 60, real: inicio + 30.seconds)
      expect(response).to have_http_status(:ok)
      expect(corpo['acampamento']['clima']).to include('chuva' => 'forte', 'desde' => m0 + 20, 'ate' => m0 + 80)
      expect(corpo['acampamento']['fogueiras'].first).to include('acesa' => false, 'combustivel_min' => 164, 'molhada' => true)
      expect(corpo['acampamento']).to include('molhado' => true, 'ao_fogo' => false)
      expect(corpo['acampamento']['faixa']).to include('faixa' => 'gelada', 'correcao' => -1)
      expect(pede(:post, "#{base}/acender", jogador, battle_map_id: mapa.id, col: 5, lin: 5, real: inicio + 31.seconds)['errors'])
        .to eq('a chuva forte apaga a fogueira sem coifa')
      expect(response).to have_http_status(:unprocessable_entity)
    end

    # a revisão às cegas do L1.13 (defeito 1): a `@vila` do controller vinha de antes do `Avanca`
    it 'a chuva forte que venceu na agenda logo antes da ação vale para ela: o acender sem coifa é 422' do
      Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1, 'lasca-de-pedra' => 1)
      pede(:post, "#{base}/colocar", jogador, battle_map_id: mapa.id, col: 5, lin: 5, item: 'fogueira-montada')
      Mundo::Agenda::Clima.marca(mundo, vila, minuto: m0 + 3, chuva: 'forte', duracao_min: 60, origem: 'teste')
      fila.push(15)
      corpo = pede(:post, "#{base}/acender", jogador, battle_map_id: mapa.id, col: 5, lin: 5, real: inicio + 6.seconds)
      expect(corpo['errors']).to eq('a chuva forte apaga a fogueira sem coifa')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(vila.reload.clima).to include('chuva' => 'forte', 'desde' => m0 + 3)
    end

    it 'alimentar: o que falta é 422; o que cabe sai do inventário' do
      Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1, 'lenha' => 2)
      pede(:post, "#{base}/colocar", jogador, battle_map_id: mapa.id, col: 5, lin: 5, item: 'fogueira-montada')
      expect(pede(:post, "#{base}/alimentar", jogador, battle_map_id: mapa.id, col: 5, lin: 5, graveto: 1)['errors'])
        .to eq('falta 1 graveto')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(pede(:post, "#{base}/alimentar", jogador, battle_map_id: mapa.id, col: 5, lin: 5, lenha: 'duas')['errors'])
        .to eq('lenha deve ser um inteiro a partir de 0')
      corpo = pede(:post, "#{base}/alimentar", jogador, battle_map_id: mapa.id, col: 5, lin: 5, lenha: 2)
      expect(response).to have_http_status(:ok)
      expect(corpo['alimentou']).to include('gastou' => { 'lenha' => 2 })
      expect(corpo['alimentou']['fogueira']).to include('combustivel_min' => 420)
      expect(corpo['inventario']['itens']).to eq([])
      expect(pede(:post, "#{base}/apagar", jogador, battle_map_id: mapa.id, col: 5, lin: 5)['errors'])
        .to eq('a fogueira já está apagada')
    end

    it 'o alpendre: entrar (+1), o cheio é 422, sair' do
      caio = entra!(terceiro, 'Caio')
      Sobreviventes::Inventario.adiciona!(ana, 'alpendre-de-galhos' => 1)
      pede(:post, "#{base}/colocar", jogador, battle_map_id: mapa.id, col: 10, lin: 5, item: 'alpendre-de-galhos')
      expect(response).to have_http_status(:created)

      corpo = pede(:post, "#{base}/abrigar", jogador, battle_map_id: mapa.id, col: 10, lin: 5)
      expect(corpo['acampamento']['faixa']).to include('faixa' => 'fresca', 'correcao' => 1)
      expect(corpo['acampamento']['abrigo']).to include('lugares' => 2, 'ocupantes' => [ana.id])
      pede(:post, "#{base}/abrigar", jogadora, battle_map_id: mapa.id, col: 10, lin: 5)
      expect(pede(:post, "#{base}/abrigar", terceiro, battle_map_id: mapa.id, col: 10, lin: 5)['errors'])
        .to eq('o alpendre está cheio')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(caio.reload.abrigo).to be_nil

      corpo = pede(:post, "#{base}/sair_do_abrigo", jogador)
      expect(corpo['acampamento']).to include('abrigo' => nil)
      expect(corpo['acampamento']['faixa']).to include('faixa' => 'fria')
      # o abrigo e a posição religam a hora gelada da hora cheia seguinte
      expect(mundo.eventos.where(tipo: 'hora_gelada', minuto: m0 + 60)).to exist
    end

    it 'quem não está de pé não acende nem põe o kit; o clima e o item inválidos são 422' do
      Sobreviventes::Inventario.adiciona!(ana, 'fogueira-montada' => 1)
      ana.update!(pv: 0, caido_em: m0)
      expect(pede(:post, "#{base}/colocar", jogador, battle_map_id: mapa.id, col: 5, lin: 5, item: 'fogueira-montada')['errors'])
        .to eq('o sobrevivente não está de pé')
      expect(response).to have_http_status(:unprocessable_entity)

      expect(pede(:post, "#{base}/clima", jogadora, chuva: 'granizo')['errors']).to include('chuva é nenhuma, fraca, forte')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(pede(:post, "#{base}/clima", jogadora, chuva: 'fraca', duracao_min: 0)['errors']).to eq('duracao_min deve ser positivo')
      Sobreviventes::Inventario.adiciona!(bruno, 'lenha' => 1)
      expect(pede(:post, "#{base}/colocar", jogadora, battle_map_id: mapa.id, col: 5, lin: 5, item: 'lenha')['errors'])
        .to eq('este item não se coloca no chão')
    end
  end
  describe 'a paliçada e a tocha de poste (R4)' do
    let!(:ana) { entra!(jogador, 'Ana') }

    it 'põe o portão com o rumo (v) e o abre e fecha pela rota; sem portão na célula, 422' do
      Sobreviventes::Inventario.adiciona!(ana, 'portao-da-palicada' => 1)
      corpo = pede(:post, "#{base}/colocar", jogador, battle_map_id: mapa.id, col: 5, lin: 5, item: 'portao-da-palicada', rumo: 'v')
      expect(response).to have_http_status(:created)
      expect(corpo['colocou']['peca']).to include('peca' => 'portao_da_palicada', 'rumo' => 'v', 'aberto' => false)

      corpo = pede(:post, "#{base}/portao", jogador, battle_map_id: mapa.id, col: 5, lin: 5)
      expect(response).to have_http_status(:ok)
      expect(corpo['portao']['aberto']).to be(true)
      expect(bloco.reload.objetos.first['aberto']).to be(true)

      pede(:post, "#{base}/portao", jogador, battle_map_id: mapa.id, col: 9, lin: 9)
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'a tocha de poste sem fogo perto: 422 pela rota de acender' do
      Sobreviventes::Inventario.adiciona!(ana, 'tocha-de-poste' => 1)
      pede(:post, "#{base}/colocar", jogador, battle_map_id: mapa.id, col: 8, lin: 8, item: 'tocha-de-poste')
      expect(response).to have_http_status(:created)
      expect(pede(:post, "#{base}/acender_tocha", jogador, battle_map_id: mapa.id, col: 8, lin: 8)['errors'])
        .to eq('precisa de fogo perto para acender a tocha')
    end
  end
end
