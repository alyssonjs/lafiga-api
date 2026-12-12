# frozen_string_literal: true

require 'rails_helper'

# A caça pela vila do servidor: o bicho do bloco, o dado selado, o arremesso, o espólio e o fogo.
RSpec.describe 'Api::V1::Player::GroupCacaController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 19, 12) }
  let(:dono) { create(:user) }
  let(:base) { "/api/v1/player/servidores/#{@servidor.id}/vila" }

  before do
    # O mundo do servidor nasce em Time.current: criá-lo dentro da viagem evita uma época futura nos testes.
    travel_to(inicio) do
      @servidor, = Servidores::Cria.call(user: dono, semente: 7)
      post "/api/v1/player/servidores/#{@servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
      @mapa = @servidor.reload.mapa_em_blocos
      @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono)
      Sobreviventes::CatalogoDaColeta.semeia!
    end
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |_original, lados|
      lados == 20 ? 20 : 4
    end
  end

  def pede(caminho, corpo = {}, depois: 1.second)
    travel_to(inicio + depois) do
      post "#{base}/#{caminho}", params: corpo, headers: bearer_headers_for(dono), as: :json
    end
    response.parsed_body
  end

  def poe(col, lin, especie = 'cervo')
    corpo = pede('caca/por', { battle_map_id: @mapa.id, col: col, lin: lin, especie: especie })
    expect(response).to have_http_status(:created), corpo.to_s
    corpo.fetch('bicho')
  end

  def alvo(bicho, col:, lin:)
    { battle_map_id: @mapa.id, bc: bicho['col'].div(MapaBloco::LADO),
      bl: bicho['lin'].div(MapaBloco::LADO), objeto_id: bicho['id'], col: col, lin: lin }
  end

  it 'espanta só dentro do alerta e muda o bicho de bloco' do
    bicho = poe(38, 10)
    longe = pede('caca/espantar', alvo(bicho, col: 60, lin: 10))
    expect(longe['bicho']).to include('col' => 38, 'lin' => 10)
    perto = pede('caca/espantar', alvo(bicho, col: 37, lin: 10))
    expect(perto['bicho']).to include('col' => 46, 'lin' => 10, 'virado' => 'l')
    expect(@mapa.mapa_blocos.find_by!(bc: 0, bl: 0).objetos.map { |o| o['id'] }).not_to include(bicho['id'])
    expect(@mapa.mapa_blocos.find_by!(bc: 1, bl: 0).objetos.map { |o| o['id'] }).to include(bicho['id'])
  end

  it 'o 20 natural abate, dobra os dados e a segunda tentativa na janela espera o fôlego' do
    bicho = poe(10, 10)
    Sobreviventes::Inventario.adiciona!(@sobrevivente, 'lanca-de-pedra' => 1)
    Sobreviventes::Equipamento.vestir!(@sobrevivente, 'lanca-de-pedra', 'main_hand')
    corpo = pede('caca/atacar', alvo(bicho, col: 9, lin: 10).merge(modo: 'golpe'))
    expect(corpo['ataque']).to include('acertou' => true, 'critico' => true, 'natural' => 20,
                                      'dano' => 10, 'abatido' => true, 'fugiu' => false)
    expect(Dados::Rolagem.find_by!(chave: corpo['ataque']['chave']).selo_confere?).to be(true)
    expect(corpo['bicho']).to include('estado' => 'abatido', 'pv' => 0)
    segunda = pede('caca/atacar', alvo(bicho, col: 9, lin: 10).merge(modo: 'golpe'))
    expect(response).to have_http_status(:unprocessable_entity)
    expect(segunda['errors']).to eq('espere o fôlego')
  end

  it 'encontro abre, desfecho fecha e o espantar recusa o bicho travado' do
    bicho = poe(10, 10, 'javali')
    aberto = pede('caca/encontro', alvo(bicho, col: 8, lin: 10))
    expect(response).to have_http_status(:ok), aberto.to_s
    expect(aberto['encontro']['bichos'].first).to include('id' => bicho['id'], 'especie' => 'javali', 'pv' => bicho['pv'])
    pede('caca/espantar', alvo(bicho, col: 9, lin: 10), depois: 2.seconds)
    expect(response).to have_http_status(:unprocessable_entity)
    fecho = pede('caca/desfecho', { battle_map_id: @mapa.id, encontro_id: aberto['encontro']['id'], rodadas: 2,
                                    pv_do_heroi: @sobrevivente.pv,
                                    bichos: [{ id: bicho['id'], desfecho: 'abatido', pv: 0, col: 10, lin: 10 }] }, depois: 5.seconds)
    expect(response).to have_http_status(:ok), fecho.to_s
    expect(fecho['bichos'].first).to include('id' => bicho['id'], 'pv' => 0)
    expect(fecho['sobrevivente']).to eq('pv' => @sobrevivente.reload.pv)
  end

  it '(doc 54 S5b) a fuga ao sair: o desfecho com bichos vazio destrava o bicho onde está' do
    bicho = poe(10, 10, 'javali')
    aberto = pede('caca/encontro', alvo(bicho, col: 8, lin: 10))
    expect(response).to have_http_status(:ok), aberto.to_s
    fuga = pede('caca/desfecho', { battle_map_id: @mapa.id, encontro_id: aberto['encontro']['id'], rodadas: 1,
                                   pv_do_heroi: @sobrevivente.pv, bichos: [] }, depois: 5.seconds)
    expect(response).to have_http_status(:ok), fuga.to_s
    solto = @mapa.mapa_blocos.find_by!(bc: 0, bl: 0).objetos.find { |o| o['id'] == bicho['id'] }
    expect(solto).to include('estado' => 'vivo')
    expect(solto).not_to have_key('encontro')
  end

  def volta(depois:)
    travel_to(inicio + depois) { get "#{base}/caca/volta", headers: bearer_headers_for(dono) }
    response.parsed_body
  end

  it '(C6.2f, E1) o pulso guarda o `mw5` no líder, a volta o devolve e o desfecho o repete; um id fora do formato dá 422' do
    bicho = poe(10, 10, 'javali')
    id = pede('caca/encontro', alvo(bicho, col: 8, lin: 10))['encontro']['id']
    pulso = { battle_map_id: @mapa.id, encontro_id: id, sessao: 1, pv_do_heroi: 3, col: 8, lin: 10, luta: { rodada: 1 } }
    pede('caca/renova', pulso.merge(mw5: 'a b!'), depois: 2.seconds)
    expect(response).to have_http_status(:unprocessable_entity)
    pede('caca/renova', pulso.merge(mw5: 'abc123def456'), depois: 3.seconds)
    expect(response).to have_http_status(:ok)
    expect(volta(depois: 4.seconds)['volta']).to include('estado' => 'viva', 'mw5' => 'abc123def456')
    fecho = pede('caca/desfecho', { battle_map_id: @mapa.id, encontro_id: id, rodadas: 1, pv_do_heroi: 3, sessao: 2, bichos: [] }, depois: 10.seconds)
    expect(response).to have_http_status(:ok), fecho.to_s
    expect(fecho['mw5']).to eq('abc123def456')
  end

  it '(doc 54 S5c) o pulso guarda a luta, a volta a devolve viva e o aparelho antigo leva 409' do
    bicho = poe(10, 10, 'javali')
    aberto = pede('caca/encontro', alvo(bicho, col: 8, lin: 10))
    id = aberto['encontro']['id']
    pulso = { battle_map_id: @mapa.id, encontro_id: id, sessao: 1, pv_do_heroi: 3, col: 8, lin: 10,
              luta: { rodada: 2, vez: 1 } }
    pede('caca/renova', pulso, depois: 10.minutes)
    expect(response).to have_http_status(:ok)
    # o pulso empurra o prazo: aos 20 min (5 depois do prazo original) a luta segue viva
    viva = volta(depois: 20.minutes)['volta']
    # a volta já grava a sessão seguinte: o aparelho antigo (sessão 1) leva 409 mesmo antes do 1º pulso do novo
    expect(viva).to include('estado' => 'viva', 'battle_map_id' => @mapa.id, 'sessao' => 2,
                            'heroi' => { 'col' => 8, 'lin' => 10 }, 'luta' => { 'rodada' => 2, 'vez' => 1 })
    pede('caca/renova', pulso, depois: 21.minutes)
    expect(response).to have_http_status(:conflict)
    pede('caca/renova', pulso.merge(sessao: 2), depois: 21.minutes)
    expect(response).to have_http_status(:ok)
    # o reataque do mesmo bicho é uma retomada: a sessão seguinte e a luta salva
    reataque = pede('caca/encontro', alvo(bicho, col: 8, lin: 10), depois: 22.minutes)['encontro']
    expect(reataque).to include('id' => id, 'sessao' => 3, 'luta' => { 'rodada' => 2, 'vez' => 1 })
    pede('caca/desfecho', { battle_map_id: @mapa.id, encontro_id: id, rodadas: 1, pv_do_heroi: 3, sessao: 1, bichos: [] },
         depois: 22.minutes)
    expect(response).to have_http_status(:conflict)
  end

  it '(doc 54 S5c) o encontro novo sobre a luta vencida aplica antes o último PV do pulso' do
    bicho = poe(10, 10, 'javali')
    aberto = pede('caca/encontro', alvo(bicho, col: 8, lin: 10))
    pv_antes = @sobrevivente.reload.pv
    pede('caca/renova', { battle_map_id: @mapa.id, encontro_id: aberto['encontro']['id'], sessao: 1,
                          pv_do_heroi: pv_antes - 1, col: 8, lin: 10, luta: {} }, depois: 1.minute)
    novo = pede('caca/encontro', alvo(bicho, col: 8, lin: 10), depois: 17.minutes)['encontro']
    expect(response).to have_http_status(:ok)
    expect(novo['id']).not_to eq(aberto['encontro']['id'])
    expect(@sobrevivente.reload.pv).to eq(pv_antes - 1)
  end

  it '(doc 54 S5c) a volta depois do prazo aplica o último PV do pulso e destrava o bicho' do
    bicho = poe(10, 10, 'javali')
    aberto = pede('caca/encontro', alvo(bicho, col: 8, lin: 10))
    pv_antes = @sobrevivente.reload.pv
    pede('caca/renova', { battle_map_id: @mapa.id, encontro_id: aberto['encontro']['id'], sessao: 1,
                          pv_do_heroi: pv_antes - 2, col: 8, lin: 10, luta: {} }, depois: 1.minute)
    expect(response).to have_http_status(:ok)
    fim = volta(depois: 17.minutes)['volta']
    expect(response).to have_http_status(:ok)
    expect(fim).to include('estado' => 'terminou')
    expect(@sobrevivente.reload.pv).to eq(pv_antes - 2)
    solto = @mapa.mapa_blocos.find_by!(bc: 0, bl: 0).objetos.find { |o| o['id'] == bicho['id'] }
    expect(solto).not_to have_key('encontro')
    expect(volta(depois: 18.minutes)['volta']).to eq('estado' => 'nenhum')
  end

  it 'o arremesso deixa a arma no chão e tira a unidade da mão e da mochila' do
    bicho = poe(10, 10, 'coelho')
    Sobreviventes::Inventario.adiciona!(@sobrevivente, 'lanca-de-pedra' => 1)
    Sobreviventes::Equipamento.vestir!(@sobrevivente, 'lanca-de-pedra', 'main_hand')
    corpo = pede('caca/atacar', alvo(bicho, col: 6, lin: 10).merge(modo: 'arremesso'))
    expect(corpo['ataque']).to include('acertou' => true, 'abatido' => true, 'desvantagem' => false)
    expect(corpo['equipamento']).to eq([])
    expect(corpo['inventario']['itens']).to eq([])
    arma = @mapa.mapa_blocos.find_by!(bc: 0, bl: 0).objetos.find { |o| o['coletavel'] == 'arma_no_chao' }
    expect(arma).to include('item' => 'lanca-de-pedra', 'col' => 10, 'lin' => 10)
    recupera = pede('coleta/coletar', { battle_map_id: @mapa.id, bc: 0, bl: 0, objeto_id: arma['id'] }, depois: 2.seconds)
    expect(recupera.dig('coleta', 'ganhou')).to eq('lanca-de-pedra' => 1)
    expect(@servidor.mundo.eventos.where(tipo: 'regenera').count).to eq(0)
  end

  it 'o abate dá carne e pele, a carcaça fica no bloco e a agenda a troca pelo bicho vivo na casa' do
    bicho = poe(10, 10, 'coelho')
    Sobreviventes::Inventario.adiciona!(@sobrevivente, 'lanca-de-pedra' => 1, 'lasca-de-pedra' => 1)
    Sobreviventes::Equipamento.vestir!(@sobrevivente, 'lanca-de-pedra', 'main_hand')
    pede('caca/atacar', alvo(bicho, col: 9, lin: 10).merge(modo: 'golpe'))
    carne = pede('caca/abate', alvo(bicho, col: 9, lin: 10).merge(acao: 'carnear'), depois: 2.seconds)
    expect(carne['abate']).to include('acao' => 'carnear', 'ganho' => { 'carne-crua' => 1 })
    # a rota antiga é o abate com acao esfolar (a d20 fixa em 20: a pele inteira, 'bom' pela margem)
    feito = pede('caca/esfolar', alvo(bicho, col: 9, lin: 10), depois: 12.seconds)
    expect(feito['abate']).to include('acao' => 'esfolar', 'ganho' => { 'pele-pequena' => 1 }, 'estado' => 'bom')
    expect(feito['inventario']['itens'].map { |i| i['api_index'] }).to include('carne-crua', 'pele-pequena')
    carcaca = @mapa.mapa_blocos.find_by!(bc: 0, bl: 0).objetos.find { |o| o['id'] == bicho['id'] }
    expect(carcaca).to include('estado' => 'abatido', 'abate' => include('feito' => %w[carnear esfolar]))
    # 1440 min de jogo / fator 40 = 36 min reais. A leitura alcança a agenda vencida.
    travel_to(inicio + 37.minutes) do
      get "#{base}/coleta", headers: bearer_headers_for(dono), as: :json
    end
    voltou = @mapa.mapa_blocos.find_by!(bc: 0, bl: 0).objetos.find { |o| o['id'] == bicho['id'] }
    expect(voltou).to include('estado' => 'vivo', 'pv' => 1, 'col' => 10, 'lin' => 10)
  end

  it 'a carne só assa perto de uma fogueira acesa; a regra aparece no catálogo' do
    Sobreviventes::Inventario.adiciona!(@sobrevivente, 'carne-crua' => 1, 'fogueira-montada' => 1,
                                                         'lasca-de-pedra' => 1)
    crua = Item.find_by!(api_index: 'carne-crua')
    pede('necessidades/comer', { item_id: crua.id })
    expect(response).to have_http_status(:unprocessable_entity)
    sem_fogo = pede('coleta/fabricar', { receita: 'carne-assada', battle_map_id: @mapa.id, col: 10, lin: 10 })
    expect(response).to have_http_status(:unprocessable_entity)
    expect(sem_fogo['errors']).to eq('precisa de uma fogueira acesa perto')
    pede('acampamento/colocar', { battle_map_id: @mapa.id, col: 11, lin: 10, item: 'fogueira-montada' })
    acendeu = pede('acampamento/acender', { battle_map_id: @mapa.id, col: 11, lin: 10 }, depois: 2.seconds)
    expect(acendeu.dig('acender', 'acendeu')).to be(true)
    fabricou = pede('coleta/fabricar', { receita: 'carne-assada', battle_map_id: @mapa.id, col: 10, lin: 10 },
                   depois: 3.seconds)
    expect(response).to have_http_status(:created)
    expect(fabricou.dig('fabricacao', 'receita')).to eq('carne-assada')
    travel_to(inicio + 3.seconds) { get "#{base}/coleta", headers: bearer_headers_for(dono), as: :json }
    regra = response.parsed_body.dig('coleta', 'receitas').find { |r| r['item'] == 'carne-assada' }
    expect(regra).to include('estacao' => 'fogueira', 'tempo_s' => 30)
    travel_to(inicio + 34.seconds) { get "#{base}/coleta", headers: bearer_headers_for(dono), as: :json }
    assada = Item.find_by!(api_index: 'carne-assada')
    comeu = pede('necessidades/comer', { item_id: assada.id }, depois: 35.seconds)
    expect(response).to have_http_status(:ok)
    expect(comeu.dig('comeu', 'gramas')).to eq(500)
  end

  it 'o lobo ignora o espantar, não foge ferido e dá o espólio próprio ao esfolar' do
    soltos = pede('matilha/soltar', { battle_map_id: @mapa.id, col: 10, lin: 10 })
    bicho = soltos.fetch('lobos').first
    alvo = alvo(bicho, col: bicho['col'] - 1, lin: bicho['lin'])
    espantado = pede('caca/espantar', alvo)
    expect(espantado['bicho']).to include('col' => bicho['col'], 'lin' => bicho['lin'])
    Sobreviventes::Inventario.adiciona!(@sobrevivente, 'lanca-de-pedra' => 1, 'lasca-de-pedra' => 1)
    Sobreviventes::Equipamento.vestir!(@sobrevivente, 'lanca-de-pedra', 'main_hand')
    ferido = pede('caca/atacar', alvo.merge(modo: 'golpe'))
    expect(ferido['ataque']).to include('fugiu' => false, 'abatido' => false)
    expect(ferido['bicho']).to include('pv' => 1, 'col' => bicho['col'])
    abatido = pede('caca/atacar', alvo.merge(modo: 'golpe'), depois: 3.seconds)
    expect(abatido['ataque']['abatido']).to be(true)
    pele = pede('caca/abate', alvo.merge(acao: 'esfolar'), depois: 4.seconds)
    expect(pele['abate']['ganho']).to eq('pele-de-lobo' => 1)
    trofeu = pede('caca/abate', alvo.merge(acao: 'trofeu'), depois: 60.seconds)
    expect(trofeu['abate']['ganho']).to eq('presa-de-lobo' => 2)
    expect(@mapa.reload.recursos['matilha_ausentes']).to include(bicho['id'])
    travel_to(inicio + 73.minutes) { get "#{base}/coleta", headers: bearer_headers_for(dono), as: :json }
    expect(@mapa.reload.recursos.fetch('matilha_ausentes')).not_to include(bicho['id'])
  end
end
