# frozen_string_literal: true

require 'rails_helper'

# Os moradores da vila da coluna pela vila do servidor (R3): a lista, abrir a porta e socorrer.
RSpec.describe 'Api::V1::Player::GroupMoradoresController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 20, 12) }
  let(:dono) { create(:user) }
  let(:base) { "/api/v1/player/servidores/#{@servidor.id}/vila" }
  let(:vila_semeada) do
    { 'col' => 60, 'lin' => 60,
      'casas' => [{ 'col' => 58, 'lin' => 58, 'asset' => 'casa_pequena', 'porta' => { 'col' => 58, 'lin' => 60 }, 'morador' => 'tome' }],
      'marcos' => [],
      'moradores' => [{ 'id' => 'tome', 'nome' => 'Tomé', 'oficio' => 'construtor', 'estado' => 'trancado', 'casa' => 0 }] }
  end

  before do
    travel_to(inicio) do
      @servidor, = Servidores::Cria.call(user: dono, semente: 7)
      post "/api/v1/player/servidores/#{@servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
      @mapa = @servidor.reload.mapa_em_blocos
      @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono)
      @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_semeada))
      @mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(@mapa, 60, 60, 12))
      @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 58, 'lin' => 61 })
    end
  end

  def chama(metodo, caminho, usuario: dono, corpo: {})
    travel_to(inicio + 1.second) do
      opcoes = metodo == :get ? {} : { params: corpo, as: :json }
      public_send(metodo, "#{base}/#{caminho}", headers: bearer_headers_for(usuario), **opcoes)
    end
    response.parsed_body
  end

  it 'lista os moradores com o estado e a casa' do
    corpo = chama(:get, 'moradores')
    expect(response).to have_http_status(:ok)
    expect(corpo['meta']).to eq('total' => 1)
    expect(corpo['moradores'].first).to include('id' => 'tome', 'estado' => 'trancado', 'oficio' => 'construtor')
    expect(corpo['moradores'].first['casa']).to include('porta' => { 'col' => 58, 'lin' => 60 })
  end

  it 'abre a porta (200), repete sem erro e recusa com 422 com lobo por perto' do
    Sobreviventes::CacaNoMundo.poe!(@mapa, col: 63, lin: 63, especie: 'lobo')
    recusa = chama(:post, 'moradores/tome/abre')
    expect(response).to have_http_status(:unprocessable_entity)
    expect(recusa['errors']).to eq('os lobos ainda rondam a casa')
    MapaBloco.where(battle_map_id: @mapa.id).each { |b| b.update!(objetos: b.objetos.reject { |o| o['tipo'] == MapaBloco::BICHO }) }
    ok = chama(:post, 'moradores/tome/abre')
    expect(response).to have_http_status(:ok)
    expect(ok).to include('ja_estava' => false)
    expect(ok['morador']).to include('estado' => 'morando', 'cama' => 0)
    expect(chama(:post, 'moradores/tome/abre')).to include('ja_estava' => true)
  end

  it 'dá 404 para o morador desconhecido e para quem não é do servidor' do
    chama(:post, 'moradores/fantasma/abre')
    expect(response).to have_http_status(:not_found)
    estranho = create(:user)
    chama(:get, 'moradores', usuario: estranho)
    expect(response).to have_http_status(:not_found)
  end

  describe 'R8: a Lia, os andarilhos e o companheiro' do
    let(:moinho) do
      { 'id' => 'moinho-velho', 'col' => 30, 'lin' => 60, 'asset' => 'celeiro', 'colunas' => 5, 'linhas' => 5,
        'porta' => { 'col' => 32, 'lin' => 61 }, 'distancia' => 30.0, 'morador' => 'lia' }
    end
    let(:moradores) do
      vila_semeada['moradores'] + [{ 'id' => 'lia', 'nome' => 'Lia', 'oficio' => 'agricultora', 'estado' => 'escondida', 'casa' => nil },
                                   { 'id' => 'companheiro', 'nome' => 'Fidel', 'oficio' => 'companheiro', 'estado' => 'morando', 'casa' => nil }]
    end

    before do
      Sobreviventes::CatalogoDaColeta.semeia!
      @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => vila_semeada.merge('moradores' => moradores), 'moinho_velho' => moinho))
    end

    it 'a lista traz a Lia escondida com o celeiro, o lugar do moinho e a guarnição (sem andarilhos nem companheiro por enquanto)' do
      corpo = chama(:get, 'moradores')
      lia = corpo['moradores'].find { |m| m['id'] == 'lia' }
      expect(lia).to include('estado' => 'escondida', 'casa' => nil)
      expect(lia['local']).to include('id' => 'moinho-velho', 'porta' => { 'col' => 32, 'lin' => 61 })
      expect(corpo['lugares']['moinho_velho']).to include('asset' => 'celeiro')
      expect(corpo['guarnicao']).to include('turno' => nil, 'em_servico' => false)
      expect(corpo).to include('companheiro' => nil, 'andarilhos' => nil)
    end

    it 'a Lia recebe as 2 porções (200), repete sem gastar e recusa com 422 sem comida' do
      @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 32, 'lin' => 62 })
      recusa = chama(:post, 'moradores/lia/alimenta')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(recusa['errors']).to match(/2 porções/)
      Sobreviventes::Inventario.adiciona!(@sobrevivente, 'fruta' => 3)
      ok = chama(:post, 'moradores/lia/alimenta')
      expect(response).to have_http_status(:ok)
      expect(ok).to include('ja_estava' => false, 'porcoes' => 2, 'itens' => { 'fruta' => 2 })
      expect(ok['morador']).to include('estado' => 'a_caminho')
      expect(ok['inventario']['itens'].map { |i| i['quantidade'] }).to eq([1])
      expect(chama(:post, 'moradores/lia/alimenta')).to include('ja_estava' => true)
    end

    it 'um companheiro por vez: o segundo jogador recebe a recusa com o nome de quem o tem (422)' do
      @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 61, 'lin' => 61 }, batimento_em: inicio)
      outro_usuario = create(:user)
      @servidor.participantes.create!(user: outro_usuario)
      post "/api/v1/player/servidores/#{@servidor.id}/vila/entrar", headers: bearer_headers_for(outro_usuario), as: :json
      outro = create(:sobrevivente, vila: @servidor.vila, user: outro_usuario, nome: 'Beto')
      outro.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => 62, 'lin' => 61 }, batimento_em: inicio)

      ok = chama(:post, 'companheiro/seguir')
      expect(response).to have_http_status(:ok)
      expect(ok['companheiro']).to include('estado' => 'segue', 'carga_g' => 10_000)
      recusa = chama(:post, 'companheiro/seguir', usuario: outro_usuario)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(recusa['errors']).to eq("Fidel está com #{@sobrevivente.nome}")
      expect(chama(:get, 'moradores', usuario: outro_usuario)['companheiro']).to include('estado' => 'segue')
      chama(:post, 'companheiro/ficar')
      expect(response).to have_http_status(:ok)
    end

    it 'acolher sem andarilhos dá 404; o gancho de dev os chama e eles chegam sozinhos' do
      chama(:post, 'andarilhos/acolhe')
      expect(response).to have_http_status(:not_found)
      @mapa.update!(recursos: @mapa.recursos.merge('vila_da_coluna' => @mapa.recursos['vila_da_coluna'].merge('marcos' => [{ 'id' => 'marco-1', 'col' => 50, 'lin' => 61 }, { 'id' => 'marco-2', 'col' => 55, 'lin' => 61 }])))
      @mapa.garante_blocos!(Servidores::Recursos.blocos_do_raio(@mapa, 55, 61, 12))
      chama(:post, 'dev/andarilhos/chama')
      expect(response).to have_http_status(:ok)
      gente = response.parsed_body['andarilhos']['gente']
      @sobrevivente.update!(posicao: { 'battle_map_id' => @mapa.id, 'col' => gente[0]['col'], 'lin' => gente[0]['lin'] + 1 })
      ok = chama(:post, 'andarilhos/acolhe')
      expect(response).to have_http_status(:ok)
      expect(ok['andarilhos']).to include('estado' => 'acolhidos')
      chega = chama(:post, 'dev/moradores/chega_ja')
      expect(chega['moradores'].select { |m| %w[guarda companheiro].include?(m['id']) }.map { |m| m['estado'] }).to eq(%w[morando morando])
    end
  end
end
