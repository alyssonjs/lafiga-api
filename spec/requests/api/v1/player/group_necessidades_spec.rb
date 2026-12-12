# frozen_string_literal: true

require 'rails_helper'

# As necessidades pela API (L1.11): ler, comer, beber, deitar, levantar e o batimento. Antes de agir, o controller
# alcança a agenda vencida (a virada do dia que já devia ter corrido). O critério do roadmap pelo caminho do jogo: o
# `dev/avancar` salta o relógio e a leitura seguinte corre a virada.
RSpec.describe 'Api::V1::Player::GroupNecessidadesController', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:dono)     { create(:user) }
  let(:jogador)  { create(:user) }
  let(:estranho) { create(:user) }
  let(:group)    { create(:group, dm_user: dono) }
  let!(:pc)      { create(:character, user: jogador, group: group) }
  let(:inicio)   { Time.utc(2026, 10, 9, 12) }
  let!(:mundo)   { create(:mundo, group: group, epoca_em: inicio, minuto_na_epoca: 720, fator: 40) }
  let(:vila)     { create(:vila, group: group) }
  let(:base)     { "/api/v1/player/groups/#{group.id}/vila/necessidades" }

  let(:fila) { [] }
  # o d20 dos testes de CON contra o FRIO (a hora gelada e o do descanso), fixo quando dado: a chave leva o id do
  # sobrevivente, que muda com o que rodou antes, e o critério do roadmap não pode depender dessa sorte
  let(:frio) { nil }
  before do
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original do |original, lados|
      next frio if frio && original.receiver.chave.match?(/\A(hora_gelada|descanso):frio:/)

      fila.empty? ? original.call(lados) : fila.shift
    end
  end

  # o corpo vem como Hash ou como as chaves soltas (`item_id: …`)
  def pede(verbo, caminho, user, corpo = nil, real: inicio + 10.seconds, **soltas)
    corpo ||= soltas.presence
    travel_to(real) { send(verbo, caminho, params: corpo, headers: bearer_headers_for(user), as: :json) }
    response.parsed_body
  end

  def entra!(user, nome)
    create(:vila_participante, vila: vila, user: user)
    create(:sobrevivente, vila: vila, user: user, nome: nome)
  end

  describe 'o critério do roadmap (dev/avancar dias sem comer)' do
    let(:frio) { 20 }

    it 'cria o sobrevivente (a primeira virada marcada); online, bebendo e dormindo: CON 10 chega ao limite em 3 dias e a 4ª virada dá a exaustão 1' do
      vilas = "/api/v1/player/groups/#{group.id}/vila"
      pede(:post, "#{vilas}/entrar", jogador)
      pede(:post, "#{vilas}/sobrevivente", jogador, sobrevivente: {
        nome: 'Ana', raca: 'human', sub_raca: 'standard', pericias: %w[athletics survival],
        atributos: { str: 15, dex: 14, con: 10, int: 12, wis: 13, cha: 8 }, aparencia: {},
        antecedente: 'acolyte', bonus: { modo: '2-1', atributos: %w[int cha] }, # sem mexer na CON (o critério conta com 10)
      })
      expect(response).to have_http_status(:created)
      expect(mundo.eventos.where(tipo: 'virada_do_dia').pluck(:minuto)).to eq([1680])

      # o batimento a cada 60 s reais; o primeiro abre a proteção de 5 min, que passa antes do primeiro dia
      real = inicio
      7.times do
        pede(:post, "#{base}/batimento", jogador, real: real)
        real += 60.seconds
      end

      dias = (1..4).map do
        pede(:post, "#{base}/batimento", jogador, real: real)
        pede(:post, "#{base}/beber", jogador, { ml: 3000 }, real: real)
        pede(:post, "#{base}/deitar", jogador, real: real)
        pede(:post, "/api/v1/dev/mundos/#{mundo.id}/avancar", jogador, { horas: 24 }, real: real)
        expect(response).to have_http_status(:ok)
        lido = pede(:get, base, jogador, real: real)['necessidades']
        real += 60.seconds
        [lido['fome']['meios_dias_sem_comer'], lido['exaustao']]
      end

      expect(dias).to eq([[2, 0], [4, 0], [6, 0], [8, 1]])
    end
  end

  it 'quem não é do grupo recebe 404; quem não entrou na vila, 403; sem sobrevivente ou sem relógio, 422' do
    pede(:get, base, estranho)
    expect(response).to have_http_status(:not_found)

    pede(:get, base, jogador)
    expect(response).to have_http_status(:forbidden)

    create(:vila_participante, vila: vila, user: jogador)
    expect(pede(:get, base, jogador)['errors']).to include('sobrevivente')
    expect(response).to have_http_status(:unprocessable_entity)

    create(:sobrevivente, vila: vila, user: jogador)
    mundo.destroy!
    expect(pede(:get, base, jogador)['errors']).to include('relógio')
    expect(response).to have_http_status(:unprocessable_entity)
  end

  context 'com o sobrevivente' do
    let!(:ana) { entra!(jogador, 'Ana') }
    let(:racao) { Item.find_or_create_by!(api_index: 'racao') { |i| i.name = 'Ração'; i.kind = 'gear' } }
    let(:cantil) do
      Item.create!(api_index: 'cantil-cheio-teste', name: 'Cantil cheio', kind: 'gear', props: { 'agua_ml' => 1000 })
    end
    let(:graveto) { Item.create!(api_index: 'graveto-necessidades', name: 'Graveto', kind: 'material') }

    it 'lê as necessidades' do
      corpo = pede(:get, base, jogador)['necessidades']
      expect(response).to have_http_status(:ok)
      expect(corpo).to include('sobrevivente_id' => ana.id, 'exaustao' => 0, 'penalidade_d20' => 0,
                               'deslocamento_ft' => 30, 'proxima_virada' => 1680, 'protegido' => false)
      expect(corpo['fome']).to include('meios_dias_sem_comer' => 0, 'limite' => 6, 'comida_g_hoje' => 0)
      expect(corpo['sede']).to include('agua_ml_hoje' => 0, 'pede' => 'sem_teste')
      expect(corpo['sono']).to include('cd' => 10)
      expect(corpo['descanso']).to include('deitado' => false, 'fecha_em' => nil)
    end

    it 'comer gasta uma ração (500 g); o que não se come é 422' do
      ana.itens.create!(item: racao, quantidade: 2)
      ana.itens.create!(item: graveto, quantidade: 1)

      corpo = pede(:post, "#{base}/comer", jogador, item_id: racao.id)
      expect(response).to have_http_status(:ok)
      expect(corpo['comeu']).to eq('gramas' => 500)
      expect(corpo['necessidades']['fome']['comida_g_hoje']).to eq(500)
      expect(ana.itens.find_by(item: racao).quantidade).to eq(1)

      pede(:post, "#{base}/comer", jogador, item_id: racao.id)
      expect(ana.itens.find_by(item: racao)).to be_nil

      expect(pede(:post, "#{base}/comer", jogador, item_id: graveto.id)['errors']).to eq('isso não se come')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(pede(:post, "#{base}/comer", jogador, item_id: racao.id)['errors']).to include('inventário')
    end

    it 'beber gasta o item com água; fora da produção, as gramas e os mL soltos' do
      ana.itens.create!(item: cantil, quantidade: 1)
      expect(pede(:post, "#{base}/beber", jogador, item_id: cantil.id)['bebeu']).to eq('ml' => 1000)
      corpo = pede(:post, "#{base}/beber", jogador, ml: 500)
      expect(corpo['necessidades']['sede']).to include('agua_ml_hoje' => 1500, 'pede' => 'teste')
      expect(pede(:post, "#{base}/comer", jogador, gramas: 250)['necessidades']['fome']['comida_g_hoje']).to eq(250)

      pede(:post, "#{base}/beber", jogador, ml: 'muito')
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'deitar e levantar antes das 8 h interrompe; depois das 8 h fecha o descanso' do
      deitou = pede(:post, "#{base}/deitar", jogador)['necessidades']['descanso']
      expect(deitou).to include('deitado' => true)
      expect(deitou['fecha_em']).to eq(deitou['deitado_em'] + 480)

      corpo = pede(:post, "#{base}/levantar", jogador, nil, real: inicio + 20.seconds)
      expect(corpo['levantou']).to eq('fechou' => false, 'interrompido' => true)
      expect(corpo['necessidades']['descanso']['deitado']).to be(false)

      ana.update!(exaustao: 1, pv: 2)
      pede(:post, "#{base}/comer", jogador, { gramas: 500 }, real: inicio + 30.seconds)
      pede(:post, "#{base}/beber", jogador, { ml: 3000 }, real: inicio + 30.seconds)
      pede(:post, "#{base}/deitar", jogador, nil, real: inicio + 30.seconds)
      # 8 h de jogo no fator 40 = 12 min reais (antes da virada das 4h)
      corpo = pede(:post, "#{base}/levantar", jogador, nil, real: inicio + 30.seconds + 12.minutes)
      expect(corpo['levantou']).to include('fechou' => true, 'dose_inteira' => true, 'exaustao' => -1)
      expect(ana.reload).to have_attributes(exaustao: 0, pv: ana.pv_max)
    end

    it 'o batimento: o primeiro é uma volta (a proteção de 5 min); o seguinte, não' do
      corpo = pede(:post, "#{base}/batimento", jogador, nil, real: inicio)
      expect(corpo['batimento']).to eq('voltou' => true)
      expect(corpo['necessidades']['protegido']).to be(true)
      expect(ana.reload.protegido_ate).to eq(inicio + 300.seconds)

      corpo = pede(:post, "#{base}/batimento", jogador, nil, real: inicio + 60.seconds)
      expect(corpo['batimento']).to eq('voltou' => false)
      expect(ana.reload).to have_attributes(batimento_em: inicio + 60.seconds, protegido_ate: inicio + 300.seconds)
    end

    it 'quem caiu não come; o batimento segue' do
      ana.update!(pv: 0, caido_em: 700)
      expect(pede(:post, "#{base}/comer", jogador, gramas: 500)['errors']).to include('de pé')
      expect(response).to have_http_status(:unprocessable_entity)
      pede(:post, "#{base}/batimento", jogador)
      expect(response).to have_http_status(:ok)
    end
  end
end
