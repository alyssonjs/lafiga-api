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

  it '(C6.2e, E5) `amizade-animal` é sinônimo de `amizade`: a conjura vale e o estado guarda a chave `amizade`' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    allow(Sobreviventes::PopulacaoDaFauna).to receive(:humor).and_return('temperamento' => 'neutro')
    a = poe_o_cervo('bicho-cervo-alias')
    corpo = pede('caca/conjura', { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'amizade-animal', circulo: 1, col: 10, lin: 10, alvo: a['id'] })
    expect(response).to have_http_status(:ok), corpo.to_s
    expect(corpo['conjura']).to include('magia' => 'amizade')
    expect(@sobrevivente.reload.tutorial['magias']).to include('gastos' => { '1' => 1 })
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

  # (C6.2f) a Amizade NA LUTA: o bicho do encontro é hostil (sem "à vista"/"neutro"); quem fica manso sai do encontro e solta a trava
  def abre_a_luta(bicho)
    corpo = pede('caca/encontro', { battle_map_id: @mapa.id, bc: 0, bl: 0, objeto_id: bicho['id'], col: 10, lin: 10 })
    expect(response).to have_http_status(:ok), corpo.to_s
    corpo['encontro']['id']
  end

  def d20_sempre(valor)
    allow_any_instance_of(Dados::Fonte::Hmac).to receive(:d).and_wrap_original { |_original, lados| lados == 20 ? valor : 4 }
  end

  def do_bloco(id)
    @mapa.mapa_blocos.find_by!(bc: 0, bl: 0).objetos.find { |o| o['id'] == id }
  end

  it '(C6.2f) a Amizade com `encontro_id` doma o bicho da luta, solta a trava e fecha o encontro quando era o único' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    d20_sempre(1)
    bicho = poe_o_cervo('bicho-cervo-luta')
    luta = abre_a_luta(bicho)
    expect(do_bloco(bicho['id'])).to have_key('encontro')
    corpo = pede('caca/conjura', { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'amizade-animal', circulo: 1, col: 10, lin: 10,
                                   alvo: bicho['id'], encontro_id: luta, pv_do_heroi: 1 })
    expect(response).to have_http_status(:ok), corpo.to_s
    expect(corpo['conjura']).to include('manso' => true, 'encontro_fechou' => true)
    expect(corpo['conjura']['sobrevivente']['pv']).to be <= 1
    expect(corpo['conjura']['alvos'].first).to include('alvo' => bicho['id'], 'manso' => true)
    expect(do_bloco(bicho['id'])).not_to have_key('encontro')
    expect(corpo['magias']['amizade']).to include(bicho['id'])
    expect(@sobrevivente.reload.tutorial['magias']['gastos']).to eq('1' => 1)
  end

  it '(C6.2f) quem resiste fica na luta (a trava segue) e o encontro não fecha' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    d20_sempre(20)
    bicho = poe_o_cervo('bicho-cervo-resiste')
    luta = abre_a_luta(bicho)
    corpo = pede('caca/conjura', { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'amizade', circulo: 1, col: 10, lin: 10,
                                   alvo: bicho['id'], encontro_id: luta })
    expect(response).to have_http_status(:ok), corpo.to_s
    expect(corpo['conjura']).to include('manso' => false, 'encontro_fechou' => false)
    expect(do_bloco(bicho['id'])['encontro']).to include('id' => luta)
  end

  it '(C6.2f) o bicho de fora do encontro é recusado: "o bicho não está nesta luta", sem gastar o espaço' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    d20_sempre(1)
    na_luta = poe_o_cervo('bicho-cervo-na-luta')
    fora = poe_o_cervo('bicho-cervo-fora', 38)
    luta = abre_a_luta(na_luta)
    corpo = pede('caca/conjura', { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'amizade', circulo: 1, col: 10, lin: 10,
                                   alvo: fora['id'], encontro_id: luta })
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to eq('o bicho não está nesta luta')
    expect(do_bloco(na_luta['id'])).to have_key('encontro')
    expect(@sobrevivente.reload.tutorial.dig('magias', 'gastos').to_h).to eq({})
  end

  def conjura_na_luta(luta, alvo, extra = {})
    pede('caca/conjura', { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'amizade', circulo: 1, col: 10, lin: 10,
                           alvo: alvo['id'], encontro_id: luta }.merge(extra))
  end

  it '(Fable C6.2f #5) o domado volta ao mundo com o PV e a célula do último pulso (o PV entre 1 e o da abertura)' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    d20_sempre(1)
    bicho = poe_o_cervo('bicho-cervo-ferido')
    luta = abre_a_luta(bicho)
    pv0 = do_bloco(bicho['id']).dig('encontro', 'pv0')
    pede('caca/renova', { battle_map_id: @mapa.id, encontro_id: luta, sessao: 1, pv_do_heroi: 5, col: 10, lin: 10,
                          luta: { v: 1, rodada: 2, combatentes: [], bichos: [{ id: bicho['id'], pv: 1, col: 12, lin: 10 }] } })
    expect(response).to have_http_status(:ok)
    corpo = conjura_na_luta(luta, bicho, sessao: 1)
    expect(response).to have_http_status(:ok), corpo.to_s
    manso = do_bloco(bicho['id'])
    expect(manso).not_to have_key('encontro')
    expect(manso['pv']).to eq([1, pv0].min)
    expect([manso['col'], manso['lin']]).to eq([12, 10])
  end

  it '(Fable C6.2f #7) o aparelho substituído (`sessao` menor) leva 409 e não doma' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    d20_sempre(1)
    bicho = poe_o_cervo('bicho-cervo-sessao')
    luta = abre_a_luta(bicho)
    pede('caca/renova', { battle_map_id: @mapa.id, encontro_id: luta, sessao: 2, pv_do_heroi: 5, col: 10, lin: 10, luta: { v: 1, rodada: 1 } })
    expect(response).to have_http_status(:ok)
    conjura_na_luta(luta, bicho, sessao: 1)
    expect(response).to have_http_status(:conflict)
    expect(do_bloco(bicho['id'])).to have_key('encontro')
    expect(@sobrevivente.reload.tutorial.dig('magias', 'gastos').to_h).to eq({})
  end

  it '(Fable C6.2f #6) a Amizade FORA da luta recusa o bicho que está em combate' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    d20_sempre(1)
    bicho = poe_o_cervo('bicho-cervo-travado')
    abre_a_luta(bicho)
    corpo = pede('caca/conjura', { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'amizade', circulo: 1, col: 10, lin: 10, alvo: bicho['id'] })
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to eq('o bicho está em combate')
  end

  it '(Fable C6.2f #12) domar o LÍDER com dois bichos: a luta e o MW5 passam ao outro e a `volta` ainda os devolve' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    d20_sempre(1)
    a = poe_o_cervo('bicho-cervo-a', 11)
    b = poe_o_cervo('bicho-cervo-b', 12)
    luta = abre_a_luta(a)
    pede('caca/renova', { battle_map_id: @mapa.id, encontro_id: luta, sessao: 1, pv_do_heroi: 5, col: 10, lin: 10, mw5: 'abc123def456',
                          luta: { v: 1, rodada: 1, combatentes: [], bichos: [] } })
    expect(response).to have_http_status(:ok)
    lider = [a, b].find { |x| do_bloco(x['id']).fetch('encontro', {}).key?('luta') }
    outro = ([a, b] - [lider]).first
    expect(do_bloco(outro['id'])).to have_key('encontro')
    corpo = conjura_na_luta(luta, lider, sessao: 1)
    expect(response).to have_http_status(:ok), corpo.to_s
    expect(corpo['conjura']['encontro_fechou']).to eq(false)
    expect(do_bloco(outro['id'])['encontro']).to include('id' => luta, 'mw5' => 'abc123def456')
    expect(do_bloco(outro['id'])['encontro']).to have_key('luta')
    travel_to(inicio + 5.seconds) { get "#{base}/caca/volta", headers: bearer_headers_for(dono) }
    expect(response.parsed_body['volta']).to include('estado' => 'viva', 'mw5' => 'abc123def456')
  end

  it '(C6.3) a Amizade publica o evento leve `caca` (os blocos dos domados), uma vez; o X-Comando repetido não publica de novo' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    d20_sempre(1)
    Servidores::Eventos::Armazem.limpa!
    bicho = poe_o_cervo('bicho-cervo-evento')
    corpo = { battle_map_id: @mapa.id, sheet_id: ficha.id, magia: 'amizade', circulo: 1, col: 10, lin: 10, alvo: bicho['id'] }
    cabecalho = bearer_headers_for(dono).merge('X-Comando' => 'caca-0001')
    expect do
      travel_to(inicio + 1.second) { post "#{base}/caca/conjura", params: corpo, headers: cabecalho, as: :json }
    end.to have_broadcasted_to("servidor_eventos_#{@servidor.id}").with { |msg|
      payload = (msg['payload'] || msg[:payload]).with_indifferent_access
      expect(payload).to include(tipo: 'caca', conta: dono.id)
      expect(payload[:dados].with_indifferent_access).to include(acao: 'conjura', battle_map_id: @mapa.id, blocos: [[0, 0]], sob: @sobrevivente.id)
      expect(payload[:dados].keys.map(&:to_s)).not_to include('pv', 'total')
    }
    expect(response).to have_http_status(:ok)
    expect do
      travel_to(inicio + 2.seconds) { post "#{base}/caca/conjura", params: corpo, headers: cabecalho, as: :json }
    end.not_to have_broadcasted_to("servidor_eventos_#{@servidor.id}")
  end

  it '(Fable 2ª #1) o pulso em OUTRO bloco não derruba a Amizade (422): o domado fica no bloco onde mora' do
    allow(Sobreviventes::Patrulheiro).to receive(:conhecidas).and_return(%w[amizade])
    d20_sempre(1)
    bicho = poe_o_cervo('bicho-cervo-dois-blocos')
    lado = MapaBloco::LADO
    create(:mapa_bloco, battle_map: @mapa, bc: 1, bl: 0, objetos: []) unless @mapa.mapa_blocos.exists?(bc: 1, bl: 0)
    luta = abre_a_luta(bicho)
    pede('caca/renova', { battle_map_id: @mapa.id, encontro_id: luta, sessao: 1, pv_do_heroi: 5, col: 10, lin: 10,
                          luta: { v: 1, rodada: 2, combatentes: [], bichos: [{ id: bicho['id'], pv: 2, col: lado + 2, lin: 10 }] } })
    expect(response).to have_http_status(:ok)
    corpo = conjura_na_luta(luta, bicho, sessao: 1)
    expect(response).to have_http_status(:ok), corpo.to_s
    manso = do_bloco(bicho['id'])
    expect(manso).not_to have_key('encontro')
    expect(manso['col'].div(lado)).to eq(0)
  end

  it '(Fable 2ª #12) o desfecho publica o evento `caca` com os blocos dos bichos' do
    Servidores::Eventos::Armazem.limpa!
    bicho = poe_o_cervo('bicho-cervo-desfecho')
    aberto = pede('caca/encontro', { battle_map_id: @mapa.id, bc: 0, bl: 0, objeto_id: bicho['id'], col: 10, lin: 10 })
    expect(response).to have_http_status(:ok), aberto.to_s
    expect do
      travel_to(inicio + 5.seconds) do
        post "#{base}/caca/desfecho", headers: bearer_headers_for(dono), as: :json,
                                      params: { battle_map_id: @mapa.id, encontro_id: aberto['encontro']['id'], rodadas: 1, pv_do_heroi: @sobrevivente.pv,
                                                bichos: [{ id: bicho['id'], desfecho: 'abatido', pv: 0, col: 11, lin: 10 }] }
      end
      expect(response).to have_http_status(:ok), response.body
    end.to have_broadcasted_to("servidor_eventos_#{@servidor.id}").with { |msg|
      dados = (msg['payload'] || msg[:payload]).with_indifferent_access[:dados].with_indifferent_access
      expect(dados).to include(acao: 'desfecho', blocos: [[0, 0]])
    }
  end
end
