# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'O tutorial da vila', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 19, 12) }
  let(:dono) { create(:user) }
  let(:jogador) { create(:user) }
  let(:group) { create(:group, dm_user: dono) }
  let(:base) { "/api/v1/player/groups/#{group.id}/vila/tutorial" }

  def pede(verbo, corpo = nil)
    send(verbo, base, params: corpo, headers: bearer_headers_for(jogador), as: :json)
    response.parsed_body
  end

  it 'cria a Vau na célula livre perto da entrada e devolve o progresso' do
    travel_to(inicio) do
      create(:character, group: group, user: jogador)
      create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40)
      vila = create(:vila, group: group)
      create(:vila_participante, vila: vila, user: jogador)
      mapa = create(:battle_map, :vila, group: group, recursos: { 'entrada' => { 'col' => 20, 'lin' => 20 } })
      create(:mapa_bloco, battle_map: mapa, bc: 0, bl: 0, recursos_versao: Servidores::Recursos::VERSAO)
      sobrevivente = create(:sobrevivente, vila: vila, user: jogador,
                                           posicao: { 'battle_map_id' => mapa.id, 'col' => 20, 'lin' => 20 })

      corpo = pede(:get)
      expect(response).to have_http_status(:ok)
      expect(corpo['tutorial']).to include('roteiro' => 'primeira-noite', 'versao' => 2, 'modo' => 'completo',
                                           'chegada_ms' => Mundo::Relogio.ms(inicio))
      ponto = corpo.fetch('guia')
      expect(ponto['battle_map_id']).to eq(mapa.id)
      expect(((ponto['col'] - 20)**2 + (ponto['lin'] - 20)**2)).to be_between(4, 25)
      expect(pede(:get)['guia']).to eq(ponto)
      expect(sobrevivente.reload.tutorial['chegada_ms']).to eq(Mundo::Relogio.ms(inicio))
    end
  end

  it 'une os feitos e recusa um modo desconhecido' do
    travel_to(inicio) do
      create(:character, group: group, user: jogador)
      create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40)
      vila = create(:vila, group: group)
      create(:vila_participante, vila: vila, user: jogador)
      create(:sobrevivente, vila: vila, user: jogador)

      pede(:post, tutorial: { feitos: ['P00-vau'], conquistas: ['fabricou:lasca-de-pedra'] })
      corpo = pede(:post, tutorial: { feitos: ['P00-vau', 'P01-pedras'], aberto: 'P02-lasca' })
      expect(corpo['tutorial']).to include('feitos' => ['P00-vau', 'P01-pedras'],
                                           'conquistas' => ['fabricou:lasca-de-pedra'], 'aberto' => 'P02-lasca')
      capitulo = pede(:post, tutorial: { feitos: ['P15-machado'] }).fetch('tutorial')
      # o machado fecha a primeira noite; a trilha só abre no amanhecer seguinte (12h do dia 0 -> 6h do dia 1 = minuto 1800)
      expect(capitulo).to include('roteiro' => 'primeira-noite', 'versao' => 2, 'trilha_abre_minuto' => 1800)
      expect(capitulo.dig('capitulos', 'primeira-noite')).to include('P00-vau', 'P15-machado')
      expect(pede(:post, tutorial: { modo: 'inventado' })['errors']).to include('modo')
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'a entrega das provas da Vau' do
    before do
      travel_to(inicio) do
        create(:character, group: group, user: jogador)
        create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40)
        vila = create(:vila, group: group)
        create(:vila_participante, vila: vila, user: jogador)
        @sobrevivente = create(:sobrevivente, vila: vila, user: jogador)
        Sobreviventes::CatalogoDaColeta.semeia!
        Sobreviventes::Tutorial.atualiza!(@sobrevivente, { 'feitos' => ['P15-machado'], 'aceitas' => ['Q-SEC-01'] }, agora: inicio)
      end
    end

    def entrega(quest = 'Q-SEC-01')
      travel_to(inicio + 1.second) do
        post "#{base}/entrega", params: { quest: quest }, headers: bearer_headers_for(jogador), as: :json
      end
      response.parsed_body
    end

    it 'tira a carne, dá a corda e grava capítulo e XP pessoal' do
      Sobreviventes::Inventario.adiciona!(@sobrevivente, 'carne-assada' => 4)
      corpo = entrega
      expect(response).to have_http_status(:ok)
      expect(corpo.fetch('tutorial')).to include('roteiro' => 'primeira-noite', 'xp' => 12,
                                                'entregues' => ['Q-SEC-01'])
      expect(corpo.dig('tutorial', 'capitulos', 'provas-da-vau')).to eq(['Q-SEC-01'])
      expect(corpo.dig('inventario', 'itens').map { |i| [i['api_index'], i['quantidade']] }).to include(['corda-de-fibra', 2])
      expect(Sobreviventes::Inventario.quantidades(@sobrevivente)['carne-assada'].to_i).to eq(0)
    end

    it 'recusa entrega sem itens e não grava XP' do
      expect(entrega['errors']).to include('falta carne-assada')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(Sobreviventes::Tutorial.para_api(@sobrevivente)['xp']).to eq(0)
    end

    it 'repetir a entrega não paga corda nem XP duas vezes' do
      Sobreviventes::Inventario.adiciona!(@sobrevivente, 'carne-assada' => 4)
      entrega
      segunda = entrega
      expect(response).to have_http_status(:ok)
      expect(segunda.dig('tutorial', 'xp')).to eq(12)
      expect(Sobreviventes::Inventario.quantidades(@sobrevivente)['corda-de-fibra']).to eq(2)
    end
  end

  describe 'o arco principal: a primeira noite e a trilha (dia 3)' do
    before do
      travel_to(inicio) do
        create(:character, group: group, user: jogador)
        create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40)
        vila = create(:vila, group: group)
        create(:vila_participante, vila: vila, user: jogador)
        @sobrevivente = create(:sobrevivente, vila: vila, user: jogador)
      end
    end

    let(:tutorial) { Sobreviventes::Tutorial }
    # fator 40: 1 min real = 40 min de jogo; do meio-dia (720) ao amanhecer (1800) são 1080 min de jogo = 27 min reais
    let(:antes_do_amanhecer) { inicio + 26.minutes }
    let(:no_amanhecer) { inicio + 27.minutes }

    it 'grava o amanhecer seguinte ao P15 e só passa para a trilha nele (as provas ficam abertas antes)' do
      progresso = tutorial.atualiza!(@sobrevivente, { 'feitos' => ['P15-machado'], 'aceitas' => ['Q-SEC-01'] }, agora: inicio)
      expect(progresso).to include('roteiro' => 'primeira-noite', 'trilha_abre_minuto' => 1800, 'aceitas' => ['Q-SEC-01'])
      expect(tutorial.para_api(@sobrevivente, agora: antes_do_amanhecer)).to include('roteiro' => 'primeira-noite')
      depois = tutorial.para_api(@sobrevivente, agora: no_amanhecer)
      expect(depois).to include('roteiro' => 'a-trilha', 'versao' => 1, 'aceitas' => ['Q-SEC-01'])
      expect(depois['capitulos']).to include('a-trilha' => [], 'provas-da-vau' => [])
    end

    it 'um sobrevivente antigo com o P15 e sem a marca ganha o amanhecer na leitura' do
      @sobrevivente.update!(tutorial: { 'feitos' => ['P00-vau', 'P15-machado'], 'aceitas' => [] })
      lido = tutorial.atualiza!(@sobrevivente, {}, agora: inicio + 2.minutes)
      expect(lido['trilha_abre_minuto']).to eq(1800)
      expect(@sobrevivente.reload.tutorial['trilha_abre_minuto']).to eq(1800)
      # a marca fica: ler depois do meio-dia seguinte não a empurra
      expect(tutorial.atualiza!(@sobrevivente, {}, agora: inicio + 10.minutes)['trilha_abre_minuto']).to eq(1800)
    end

    it 'dá 12 XP uma vez por passo da trilha e lista os feitos no capítulo' do
      tutorial.atualiza!(@sobrevivente, { 'feitos' => ['P15-machado'] }, agora: inicio)
      um = tutorial.atualiza!(@sobrevivente, { 'feitos' => ['T01-trilha'] }, agora: no_amanhecer)
      expect(um['xp']).to eq(12)
      dois = tutorial.atualiza!(@sobrevivente, { 'feitos' => ['T01-trilha', 'T02-marcos'] }, agora: no_amanhecer)
      expect(dois['xp']).to eq(24)
      repete = tutorial.atualiza!(@sobrevivente, { 'feitos' => ['T01-trilha', 'T02-marcos'] }, agora: no_amanhecer)
      expect(repete['xp']).to eq(24)
      expect(repete.dig('capitulos', 'a-trilha')).to eq(%w[T01-trilha T02-marcos])
    end

    it 'passa da trilha para a defesa (dias 4–5) no amanhecer seguinte ao T06, com +12 XP por passo D0x e o aberto aceito' do
      trilha = %w[P15-machado T01-trilha T02-marcos T03-vila T04-matilha T05-portas T06-noite]
      # o T06 fecha às 1920 (30 min reais depois do meio-dia): a defesa abre no amanhecer do dia seguinte, 3240 (63 min reais)
      tutorial.atualiza!(@sobrevivente, { 'feitos' => ['P15-machado'] }, agora: inicio)
      fechou = tutorial.atualiza!(@sobrevivente, { 'feitos' => trilha }, agora: inicio + 30.minutes)
      expect(fechou).to include('roteiro' => 'a-trilha', 'trilha_abre_minuto' => 1800, 'defesa_abre_minuto' => 3240, 'xp' => 72)
      expect(tutorial.para_api(@sobrevivente, agora: inicio + 62.minutes)).to include('roteiro' => 'a-trilha')
      depois = tutorial.para_api(@sobrevivente, agora: inicio + 63.minutes)
      expect(depois).to include('roteiro' => 'a-defesa', 'versao' => 1)
      expect(depois['capitulos']).to include('a-trilha' => trilha.drop(1), 'a-defesa' => [])
      um = tutorial.atualiza!(@sobrevivente, { 'feitos' => ['D01-estacas'], 'aberto' => 'D02-palicada' }, agora: inicio + 64.minutes)
      expect(um).to include('xp' => 84, 'aberto' => 'D02-palicada')
      expect(um.dig('capitulos', 'a-defesa')).to eq(['D01-estacas'])
      repete = tutorial.atualiza!(@sobrevivente, { 'feitos' => %w[D01-estacas D02-palicada] }, agora: inicio + 65.minutes)
      expect(repete['xp']).to eq(96)
      expect(tutorial.atualiza!(@sobrevivente, { 'feitos' => %w[D01-estacas D02-palicada] }, agora: inicio + 66.minutes)['xp']).to eq(96)
    end

    it 'um sobrevivente com o T06 e sem a marca da defesa ganha o amanhecer na leitura, e a marca não anda depois' do
      @sobrevivente.update!(tutorial: { 'feitos' => %w[P15-machado T06-noite], 'trilha_abre_minuto' => 1800 })
      lido = tutorial.atualiza!(@sobrevivente, {}, agora: inicio + 40.minutes)
      expect(lido['defesa_abre_minuto']).to eq(3240)
      expect(tutorial.atualiza!(@sobrevivente, {}, agora: inicio + 90.minutes)['defesa_abre_minuto']).to eq(3240)
    end

    it 'os dias 7–10 (R9): cada capítulo abre no amanhecer seguinte ao último passo do anterior, com +12 XP uma vez por passo' do
      antes = %w[P15-machado] + tutorial::PASSOS_DA_TRILHA + tutorial::PASSOS_DA_DEFESA + tutorial::PASSOS_DO_CAMINHO
      @sobrevivente.update!(tutorial: { 'feitos' => antes, 'trilha_abre_minuto' => 0, 'defesa_abre_minuto' => 0, 'caminho_abre_minuto' => 0 })
      # o C03 já está feito às 1120 (o meio-dia + 400 min): a semente abre no amanhecer seguinte, 1800 (27 min reais)
      lido = tutorial.atualiza!(@sobrevivente, {}, agora: inicio + 10.minutes)
      expect(lido).to include('roteiro' => 'o-caminho', 'semente_abre_minuto' => 1800)
      expect(tutorial.para_api(@sobrevivente, agora: antes_do_amanhecer)).to include('roteiro' => 'o-caminho')
      expect(tutorial.para_api(@sobrevivente, agora: no_amanhecer)).to include('roteiro' => 'a-semente', 'versao' => 1)
      um = tutorial.atualiza!(@sobrevivente, { 'feitos' => %w[S01-moinho], 'aberto' => 'S02-comida' }, agora: no_amanhecer)
      expect(um).to include('xp' => 12, 'aberto' => 'S02-comida')
      repete = tutorial.atualiza!(@sobrevivente, { 'feitos' => %w[S01-moinho] }, agora: no_amanhecer)
      expect(repete['xp']).to eq(12)
      # o S03 (que fecha a semente) grava a abertura da horta no amanhecer seguinte; a horta, a do ferro, e o ferro, a da torre
      fechou = tutorial.atualiza!(@sobrevivente, { 'feitos' => tutorial::PASSOS_DA_SEMENTE }, agora: no_amanhecer)
      expect(fechou).to include('xp' => 36, 'horta_abre_minuto' => 3240)
      expect(tutorial.para_api(@sobrevivente, agora: no_amanhecer)).to include('roteiro' => 'a-semente')
      expect(tutorial.para_api(@sobrevivente, agora: inicio + 63.minutes)).to include('roteiro' => 'a-horta')
      resto = tutorial::PASSOS_DA_HORTA + tutorial::PASSOS_DO_FERRO + tutorial::PASSOS_DA_TORRE
      tudo = tutorial.atualiza!(@sobrevivente, { 'feitos' => tutorial::PASSOS_DA_SEMENTE + resto }, agora: inicio + 100.minutes)
      expect(tudo['xp']).to eq(36 + (resto.size * 12))
      expect(tudo['capitulos']).to include('a-semente' => tutorial::PASSOS_DA_SEMENTE, 'a-horta' => tutorial::PASSOS_DA_HORTA,
                                           'o-ferro' => tutorial::PASSOS_DO_FERRO, 'a-torre' => tutorial::PASSOS_DA_TORRE)
      expect(tudo).to include('horta_abre_minuto', 'ferro_abre_minuto', 'torre_abre_minuto')
    end

    it 'recusa conquistas que não são uma lista de ids' do
      expect { tutorial.atualiza!(@sobrevivente, { 'conquistas' => 'chegou:marco-1' }, agora: inicio) }
        .to raise_error(Sobreviventes::Tutorial::Recusa)
    end
  end

  describe 'a vila da coluna (R2)' do
    it 'devolve a vila do mapa em que o sobrevivente está, com o id do mapa, ou nulo enquanto não houver' do
      travel_to(inicio) do
        create(:character, group: group, user: jogador)
        create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40)
        vila = create(:vila, group: group)
        create(:vila_participante, vila: vila, user: jogador)
        mapa = create(:battle_map, :vila, group: group, recursos: { 'entrada' => { 'col' => 20, 'lin' => 20 } })
        create(:sobrevivente, vila: vila, user: jogador, posicao: { 'battle_map_id' => mapa.id, 'col' => 20, 'lin' => 20 })

        get "#{base.sub('/tutorial', '')}/vila_da_coluna", headers: bearer_headers_for(jogador), as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to eq('vila_da_coluna' => nil)

        dado = { 'col' => 140, 'lin' => 20, 'casas' => [], 'marcos' => [], 'moradores' => [] }
        mapa.update!(recursos: mapa.recursos.merge('vila_da_coluna' => dado))
        get "#{base.sub('/tutorial', '')}/vila_da_coluna", headers: bearer_headers_for(jogador), as: :json
        expect(response.parsed_body['vila_da_coluna']).to eq(dado.merge('battle_map_id' => mapa.id))
      end
    end
  end
end
