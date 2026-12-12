# frozen_string_literal: true

require 'rails_helper'

# POST .../vila/caca/conjura (doc 52 C5): a ficha é do usuário (senão 403), o espaço é gasto e o teto é do servidor (senão 422).
RSpec.describe 'Api::V1::Player::GroupCacaController#conjura', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:inicio) { Time.utc(2026, 10, 19, 12) }
  let(:dono) { create(:user) }
  let(:base) { "/api/v1/player/servidores/#{@servidor.id}/vila" }
  let(:ficha) { create(:sheet, character: create(:character, user: dono), current_level: 9, wis: 17) }
  let(:alheia) { create(:sheet, character: create(:character, user: create(:user)), current_level: 9, wis: 17) }

  before do
    travel_to(inicio) do
      @servidor, = Servidores::Cria.call(user: dono, semente: 7)
      post "/api/v1/player/servidores/#{@servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
      @mapa = @servidor.reload.mapa_em_blocos
      @sobrevivente = create(:sobrevivente, vila: @servidor.vila, user: dono)
      Sobreviventes::CatalogoDaColeta.semeia!
    end
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[marca passos])
    allow(SpellRules).to receive(:standard_slot_table).and_return(Hash.new(0).merge('1' => 1))
  end

  def pede(caminho, corpo = {})
    travel_to(inicio + 1.second) { post "#{base}/#{caminho}", params: corpo, headers: bearer_headers_for(dono), as: :json }
    response.parsed_body
  end

  def conjura(sheet, extra = {})
    pede('caca/conjura', { battle_map_id: @mapa.id, sheet_id: sheet.id, magia: 'passos', circulo: 2, col: 10, lin: 10 }.merge(extra))
  end

  it '200 com a ficha própria: gasta o espaço no livro da caça (a ficha da mesa fica como estava) e devolve as magias de pé' do
    allow(SpellRules).to receive(:standard_slot_table).and_return(Hash.new(0).merge('2' => 1))
    corpo = conjura(ficha)
    expect(response).to have_http_status(:ok), corpo.to_s
    expect(corpo['conjura']).to include('magia' => 'passos', 'sem_rastro' => true)
    expect(corpo).not_to include('runtime')
    expect(corpo['magias']).to include('passos', 'gastos' => { '2' => 1 })
    expect(ficha.reload.runtime!.spell_slots_used).to eq({})
  end

  it '403 com a ficha de outra conta' do
    corpo = conjura(alheia)
    expect(response).to have_http_status(:forbidden)
    expect(corpo['errors']).to eq('ficha não encontrada')
  end

  it '422 sem espaço no círculo, sem gastar' do
    corpo = conjura(ficha)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to match(/espaço de 2º/)
    expect(ficha.reload.runtime!.spell_slots_used).to eq({})
  end
  def poe_o_cervo(id, col = 11)
    bicho = Sobreviventes::CacaNoMundo.novo_bicho('cervo', col, 10).merge('id' => id)
    bloco = @mapa.mapa_blocos.find_by(bc: 0, bl: 0)
    bloco ? bloco.update!(objetos: bloco.objetos + [bicho]) : create(:mapa_bloco, battle_map: @mapa, bc: 0, bl: 0, objetos: [bicho])
    bicho
  end

  it 'o teto DE FATO: com total 1 no 1º círculo a 1ª Marca dá 200 e a 2ª dá 422 sem espaço; o gasto fica no sobrevivente (`gastos`)' do
    bicho = poe_o_cervo('bicho-cervo-teto')
    marca = { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'marca', circulo: 1, col: 10, lin: 10, alvo: bicho['id'] }
    corpo = pede('caca/conjura', marca)
    expect(response).to have_http_status(:ok), corpo.to_s
    corpo = pede('caca/conjura', marca)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to match(/sem espaço de 1º/)
    expect(ficha.reload.runtime!.spell_slots_used).to eq({})
    expect(@sobrevivente.reload.tutorial['magias']['gastos']).to eq('1' => 1)
  end

  it '(C6.1) a Amizade no 2º círculo leva `alvos`: dois bichos, um dado cada; no 1º o segundo bicho dá 422 sem gastar' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    allow(SpellRules).to receive(:standard_slot_table).and_return(Hash.new(0).merge('1' => 1, '2' => 1))
    allow(Sobreviventes::PopulacaoDaFauna).to receive(:humor).and_return('temperamento' => 'neutro')
    a = poe_o_cervo('bicho-cervo-a')
    b = poe_o_cervo('bicho-cervo-b', 12)
    amizade = { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'amizade', col: 10, lin: 10, alvo: a['id'], alvos: [b['id']] }
    corpo = pede('caca/conjura', amizade.merge(circulo: 1))
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to eq('no 1º círculo a Amizade pega até 1 bicho')
    corpo = pede('caca/conjura', amizade.merge(circulo: 2))
    expect(response).to have_http_status(:ok), corpo.to_s
    expect(corpo['conjura']['alvos'].map { |r| r['alvo'] }).to eq([a['id'], b['id']])
    expect(@sobrevivente.reload.tutorial['magias']['gastos']).to eq('2' => 1)
  end

  it 'o descanso longo da FICHA não devolve o espaço da caça; o descanso longo do JOGO devolve e solta a ficha' do
    bicho = poe_o_cervo('bicho-cervo-teto')
    marca = { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'marca', circulo: 1, col: 10, lin: 10, alvo: bicho['id'] }
    pede('caca/conjura', marca)
    ficha.runtime!.update!(spell_slots_used: {}) # a ficha descansou por fora
    pede('caca/conjura', marca)
    expect(response).to have_http_status(:unprocessable_entity)
    Sobreviventes::MagiaDaCaca.recarga_do_descanso!(@sobrevivente.reload)
    expect(@sobrevivente.reload.tutorial).not_to include('ficha_da_caca')
    expect(@sobrevivente.tutorial['magias']).not_to include('gastos')
    expect(@sobrevivente.tutorial['magias']).not_to include('marca') # dormir acaba a concentração
    pede('caca/conjura', marca)
    expect(response).to have_http_status(:ok)
  end

  it 'a conjura amarra a ficha (o rastro só lê): outra ficha dá 422 com o nome da amarrada; o descanso solta' do
    outra = create(:sheet, character: create(:character, user: dono), current_level: 9, wis: 17)
    @sobrevivente.update!(tutorial: { 'feitos' => ['P01'] })
    pede('caca/rastreia', { battle_map_id: @mapa.id, sheet_id: outra.id, col: 10, lin: 10 })
    expect(@sobrevivente.reload.tutorial).not_to include('ficha_da_caca')
    conjura(ficha, magia: 'marca', circulo: 1, alvo: poe_o_cervo('bicho-cervo-amarra')['id'])
    expect(@sobrevivente.reload.tutorial).to include('ficha_da_caca' => ficha.id, 'feitos' => ['P01'])
    corpo = conjura(outra)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to eq("este sobrevivente conjura com a ficha de #{ficha.character.name}; troca no descanso longo")
    Sobreviventes::MagiaDaCaca.recarga_do_descanso!(@sobrevivente.reload)
    expect(@sobrevivente.reload.tutorial).to include('feitos' => ['P01'])
    expect(@sobrevivente.tutorial).not_to include('ficha_da_caca')
    conjura(outra)
    expect(@sobrevivente.reload.tutorial['ficha_da_caca']).to eq(outra.id)
  end

  describe 'mover a Marca (`mover: true`)' do
    let(:marcar) { { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'marca', circulo: 1, col: 10, lin: 10 } }

    def morre(id)
      bloco = @mapa.mapa_blocos.find_by(bc: 0, bl: 0)
      bloco.update!(objetos: bloco.objetos.map { |o| o['id'] == id ? o.merge('estado' => 'abatido', 'pv' => 0) : o })
    end

    it '422 sem Marca e com o marcado vivo; com o marcado abatido move, sem gastar espaço e mantendo o ate_min' do
      velho = poe_o_cervo('bicho-cervo-velho')
      novo = poe_o_cervo('bicho-cervo-novo', 12)
      corpo = pede('caca/conjura', marcar.merge(mover: true, alvo: novo['id']))
      expect(corpo['errors']).to eq('não há Marca ativa')
      ate = pede('caca/conjura', marcar.merge(alvo: velho['id']))['conjura']['ate_min']
      corpo = pede('caca/conjura', marcar.merge(mover: true, alvo: novo['id']))
      expect(response).to have_http_status(:unprocessable_entity)
      expect(corpo['errors']).to eq('a Marca ainda está no bicho vivo')
      morre(velho['id'])
      corpo = pede('caca/conjura', marcar.merge(mover: true, alvo: novo['id']))
      expect(response).to have_http_status(:ok), corpo.to_s
      expect(corpo['conjura']).to include('mover' => true, 'alvo' => 'bicho-cervo-novo', 'ate_min' => ate)
      expect(corpo['magias']['marca']).to include('alvo' => 'bicho-cervo-novo', 'ate_min' => ate)
      expect(@sobrevivente.reload.tutorial['magias']['gastos']).to eq('1' => 1)
      expect(ficha.reload.runtime!.spell_slots_used).to eq({})
    end

    it '422 se o novo alvo está longe ou já caiu' do
      velho = poe_o_cervo('bicho-cervo-velho')
      longe = poe_o_cervo('bicho-cervo-longe', 30)
      pede('caca/conjura', marcar.merge(alvo: velho['id']))
      morre(velho['id'])
      expect(pede('caca/conjura', marcar.merge(mover: true, alvo: longe['id']))['errors']).to eq('longe demais')
      expect(pede('caca/conjura', marcar.merge(mover: true, alvo: velho['id']))['errors']).to eq('o bicho já caiu')
    end

    it '422 se a Marca foi posta noutro mapa (lá o marcado pode estar vivo)' do
      novo = poe_o_cervo('bicho-cervo-novo', 12)
      t = @sobrevivente.reload.tutorial || {}
      @sobrevivente.update!(tutorial: t.merge('magias' => { 'marca' => { 'alvo' => 'bicho-de-la', 'mapa_id' => @mapa.id + 1, 'ate_min' => 99_999_999 } }))
      expect(pede('caca/conjura', marcar.merge(mover: true, alvo: novo['id']))['errors']).to eq('o marcado está noutro mapa')
    end
  end

  it 'GET vila/tutorial traz a amizade do GRUPO: o manso de um colega aparece, o vencido não' do
    colega = create(:sobrevivente, vila: @servidor.vila, user: create(:user))
    colega.update!(tutorial: { 'magias' => { 'amizade' => { 'bicho-a' => 99_999_999, 'bicho-b' => 1 } } })
    travel_to(inicio + 1.second) { get "#{base}/tutorial", headers: bearer_headers_for(dono), as: :json }
    expect(response.parsed_body['amizade_do_grupo']).to eq('bicho-a' => 99_999_999)
  end
end
