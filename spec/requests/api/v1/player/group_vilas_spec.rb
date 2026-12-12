# frozen_string_literal: true

require 'rails_helper'

# A vila e o sobrevivente pela API (L1.7 só o servidor, L1.10): entrar, ler o catálogo, criar e ler, com duas contas.
RSpec.describe 'Api::V1::Player::GroupVilasController e GroupSobreviventesController', type: :request do
  let(:dono)     { create(:user) }
  let(:jogador)  { create(:user) }
  let(:estranho) { create(:user) }
  let(:group)    { create(:group, dm_user: dono) }
  let!(:pc)      { create(:character, user: jogador, group: group) }
  let(:base)     { "/api/v1/player/groups/#{group.id}/vila" }

  let(:ficha) do
    {
      nome: 'Brena', raca: 'dwarf', sub_raca: 'hill',
      atributos: { str: 14, dex: 12, con: 15, int: 8, wis: 13, cha: 10 },
      pericias: %w[survival medicine], aparencia: { corpo: 'feminino', cabelo: 'trança' },
      # o Sábio (DD-112): Arcanismo e História, nenhuma das 6 da vila; o bônus do 2024 entre CON, INT e SAB (DD-116)
      antecedente: 'sage', bonus: { modo: '2-1', atributos: %w[int wis] },
    }
  end

  def pede(verbo, caminho, user, corpo = nil)
    send(verbo, caminho, params: corpo, headers: bearer_headers_for(user), as: :json)
    response.parsed_body
  end

  describe 'a vila' do
    it 'antes da primeira entrada, a vila é nula' do
      corpo = pede(:get, base, jogador)
      expect(response).to have_http_status(:ok)
      expect(corpo).to eq('vila' => nil, 'participante' => false, 'sobrevivente' => nil)
    end

    it 'a paliçada (R4): sem a vila da coluna a chave não vem; com ela, o anel aberto e as brechas' do
      pede(:post, "#{base}/entrar", jogador)
      expect(pede(:get, base, jogador)).not_to have_key('palicada')
      expect(response.parsed_body).not_to have_key('defesa')

      mapa = create(:battle_map, :vila, group: group)
      mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => { 'col' => 20, 'lin' => 20, 'moradores' => [] }))
      corpo = pede(:get, base, jogador)
      expect(corpo['palicada']).to include('fechado' => false)
      expect(corpo['palicada']['brechas']).to all(include('col', 'lin'))
      # a onda da 1ª defesa (R5): sem onda nem vitória, aguardando
      expect(corpo['defesa']).to eq('estado' => 'aguardando', 'primeira_defesa_em' => nil, 'ultima_perdida_em' => nil)
    end

    it 'entrar cria (201); entrar de novo, 200; o dono sem personagem também entra' do
      corpo = pede(:post, "#{base}/entrar", jogador)
      expect(response).to have_http_status(:created)
      expect(corpo['vila']).to include('group_id' => group.id, 'limite' => 5)

      pede(:post, "#{base}/entrar", jogador)
      expect(response).to have_http_status(:ok)

      pede(:post, "#{base}/entrar", dono)
      expect(response).to have_http_status(:created)
      expect(pede(:get, base, dono)['vila']['participantes'].map { |p| p['user_id'] }).to eq([jogador.id, dono.id])
    end

    it 'a vila cheia responde 422' do
      vila = create(:vila, group: group)
      5.times { create(:vila_participante, vila: vila) }
      corpo = pede(:post, "#{base}/entrar", jogador)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(corpo['errors']).to include('cheia')
    end

    it 'quem não é do grupo recebe 404 em tudo' do
      [[:get, base], [:post, "#{base}/entrar"], [:get, "#{base}/criacao"], [:get, "#{base}/sobrevivente"],
       [:post, "#{base}/sobrevivente"]].each do |verbo, caminho|
        pede(verbo, caminho, estranho, verbo == :post ? { sobrevivente: ficha } : nil)
        expect(response).to have_http_status(:not_found), "#{verbo} #{caminho}"
      end
    end

    it 'sem token, 401' do
      get base, as: :json
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'a criação' do
    it 'o catálogo traz as raças, a matriz e as 6 perícias' do
      corpo = pede(:get, "#{base}/criacao", jogador)
      expect(response).to have_http_status(:ok)
      expect(corpo).to include('matriz_padrao' => [15, 14, 13, 12, 10, 8], 'pericias_na_criacao' => 2, 'pv_base' => 8,
                               'pericias' => %w[athletics survival nature medicine perception stealth])
      anao = corpo['racas'].find { |r| r['id'] == 'dwarf' }
      expect(anao['sub_racas'].find { |s| s['id'] == 'hill' }['tracos'])
        .to eq('deslocamento_ft' => 25, 'visao_no_escuro_ft' => 60, 'resistencias' => ['veneno'])
      expect(corpo['meta']['total']).to eq(corpo['racas'].size)
    end

    it 'o catálogo traz os 13 antecedentes: a estrela em 6, o bônus do 2024 ou o livre, o item e a lembrança' do
      corpo = pede(:get, "#{base}/criacao", jogador)
      expect(corpo['antecedentes'].size).to eq(13)
      expect(corpo['antecedentes'].select { |a| a['bom_para_sobreviver'] }.map { |a| a['id'] })
        .to match_array(%w[outlander sailor folk-hero hermit soldier urchin])
      expect(corpo['bonus_de_atributo']).to eq('modos' => %w[2-1 1-1-1], 'teto' => 20)
      soldado, forasteiro = %w[soldier outlander].map { |id| corpo['antecedentes'].find { |a| a['id'] == id } }
      expect(soldado['bonus']).to eq('livre' => false, 'atributos' => %w[str dex con])
      expect(forasteiro).to include(
        'nome' => 'Forasteiro', 'pericias_da_vila' => %w[athletics survival], 'pericias_mais_tarde' => [],
        'bonus' => { 'livre' => true, 'atributos' => %w[str dex con int wis cha] },
        'item_util' => [{ 'api_index' => 'lanca-de-pedra', 'nome' => 'Lança de pedra', 'quantidade' => 1 }],
      )
      expect(forasteiro['caracteristica']).to include('nome' => 'Andarilho', 'efeitos' => %w[vantagem_no_forrageio anda_na_mata_fechada])
      expect(forasteiro['tracos_sugeridos'].keys).to eq(%w[personalidade ideal vinculo defeito])
    end

    it 'sem entrar na vila, criar dá 403' do
      pede(:post, "#{base}/sobrevivente", jogador, sobrevivente: ficha)
      expect(response).to have_http_status(:forbidden)
    end

    it 'cria do zero: os traços da raça copiados, PV 8 + CON, o estado inicial' do
      pede(:post, "#{base}/entrar", jogador)
      corpo = pede(:post, "#{base}/sobrevivente", jogador, sobrevivente: ficha)

      expect(response).to have_http_status(:created)
      expect(corpo['sobrevivente']).to include(
        'nome' => 'Brena', 'raca' => 'dwarf', 'sub_raca' => 'hill', 'pv' => 10, 'pv_max' => 10, 'proficiencia' => 2,
        'dados_de_vida' => 1, 'exaustao' => 0, 'come_da_pilha' => false, 'pericias' => %w[survival medicine],
        'tracos' => { 'deslocamento_ft' => 25, 'visao_no_escuro_ft' => 60, 'resistencias' => ['veneno'] },
        'atributos' => { 'str' => 14, 'dex' => 12, 'con' => 15, 'int' => 10, 'wis' => 14, 'cha' => 10 },
        'aparencia' => { 'corpo' => 'feminino', 'cabelo' => 'trança' }, 'peso_g' => 1000,
        'antecedente' => 'sage', 'bonus_de_atributo' => { 'int' => 2, 'wis' => 1 },
        'pericias_mais_tarde' => %w[arcana history], 'ferramentas' => [], 'tracos_pessoais' => {},
      )
      expect(corpo['sobrevivente']['itens'].map { |i| [i['api_index'], i['quantidade'], i['peso_g']] })
        .to eq([['fruta', 2, 1000], ['lembranca-carta-de-colega', 1, 0]])
      expect(corpo['sobrevivente']['modificadores']).to include('con' => 2, 'int' => 0, 'wis' => 2)
      expect(pede(:get, "#{base}/sobrevivente", jogador)['sobrevivente']['id']).to eq(corpo['sobrevivente']['id'])
    end

    it 'sem bônus da RAÇA (DD-52); com o do ANTECEDENTE (DD-116): o anão da colina não ganha +2 CON, o Sábio dá +2' do
      pede(:post, "#{base}/entrar", jogador)
      corpo = pede(:post, "#{base}/sobrevivente", jogador, sobrevivente: ficha.merge(
        atributos: ficha[:atributos].merge(con: 8, int: 15), bonus: { modo: '2-1', atributos: %w[con wis] },
      ))
      expect(corpo['sobrevivente']['atributos']).to include('con' => 10, 'int' => 15, 'wis' => 14)
      expect(corpo['sobrevivente']['pv']).to eq(8)
    end

    it 'o Forasteiro: as 2 dele somam às 2 livres, a lança e o troféu na bolsa, o instrumento aprendido, os traços' do
      pede(:post, "#{base}/entrar", jogador)
      corpo = pede(:post, "#{base}/sobrevivente", jogador, sobrevivente: ficha.merge(
        antecedente: 'outlander', pericias: %w[nature medicine], bonus: { modo: '1-1-1', atributos: %w[wis cha int] },
        tracos: { personalidade: 'Falo pouco.', defeito: ' ', ideal: 'Natureza.' },
      ))
      expect(response).to have_http_status(:created)
      expect(corpo['sobrevivente']).to include(
        'pericias' => %w[athletics survival nature medicine], 'ferramentas' => ['Instrumento musical (à escolha)'],
        'tracos_pessoais' => { 'personalidade' => 'Falo pouco.', 'ideal' => 'Natureza.' },
        'bonus_de_atributo' => { 'wis' => 1, 'cha' => 1, 'int' => 1 },
      )
      expect(corpo['sobrevivente']['itens'].map { |i| i['api_index'] }).to eq(%w[lanca-de-pedra lembranca-trofeu-de-caca])
    end

    it 'recusa com 422 sem antecedente, a livre que repete a do antecedente e o bônus fora da tríade do 2024' do
      pede(:post, "#{base}/entrar", jogador)
      {
        ficha.except(:antecedente) => 'falta o antecedente',
        ficha.merge(antecedente: 'outlander', pericias: %w[survival nature]) => 'o antecedente já dá survival; escolha outra',
        ficha.merge(antecedente: 'soldier', pericias: %w[nature medicine], bonus: { modo: '2-1', atributos: %w[wis str] }) =>
          'o antecedente soldier só aumenta str, dex, con',
        ficha.except(:bonus) => 'o bônus é 2-1 ou 1-1-1',
      }.each do |errada, erro|
        corpo = pede(:post, "#{base}/sobrevivente", jogador, sobrevivente: errada)
        expect(response).to have_http_status(:unprocessable_entity), errada.inspect
        expect(corpo['errors']).to eq([erro])
      end
      expect(Sobrevivente.count).to eq(0)
      expect(SobreviventeItem.count).to eq(0)
    end

    it 'duas contas, um sobrevivente cada; a segunda criação da mesma conta é 422' do
      pede(:post, "#{base}/entrar", jogador)
      pede(:post, "#{base}/entrar", dono)
      pede(:post, "#{base}/sobrevivente", jogador, sobrevivente: ficha)
      pede(:post, "#{base}/sobrevivente", dono, sobrevivente: ficha.merge(nome: 'Caio', raca: 'human', sub_raca: 'standard'))
      expect(response).to have_http_status(:created)

      corpo = pede(:post, "#{base}/sobrevivente", jogador, sobrevivente: ficha)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(corpo['errors'].join).to include('já há um sobrevivente')

      expect(pede(:get, base, dono)['sobrevivente']['nome']).to eq('Caio')
      expect(pede(:get, base, jogador)['sobrevivente']['nome']).to eq('Brena')
    end

    it 'recusa com 422 a matriz errada, a perícia de fora e a raça desconhecida' do
      pede(:post, "#{base}/entrar", jogador)
      [
        ficha.merge(atributos: ficha[:atributos].merge(str: 18)),
        ficha.merge(pericias: %w[survival arcana]),
        ficha.merge(raca: 'orc_inventado', sub_raca: nil),
        ficha.merge(sub_raca: nil),
        ficha.merge(nome: ' '),
      ].each do |errada|
        corpo = pede(:post, "#{base}/sobrevivente", jogador, sobrevivente: errada)
        expect(response).to have_http_status(:unprocessable_entity), errada.inspect
        expect(corpo['errors']).to be_an(Array).and be_present
      end
      expect(Sobrevivente.count).to eq(0)
    end
  end
end
