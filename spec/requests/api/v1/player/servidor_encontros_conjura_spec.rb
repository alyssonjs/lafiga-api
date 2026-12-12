# frozen_string_literal: true

require 'rails_helper'

# doc 56: POST .../encontros/:id/conjura — o anfitrião resolve a magia pelo núcleo das regras com a semente do encontro.
# Fase 2: o servidor é a AUTORIDADE — aplica no estado guardado, gasta o espaço no livro e sobe o `v`.
RSpec.describe 'Api::V1::Player::ServidorEncontros#conjura', type: :request do
  let(:dono) { create(:user) }
  let(:amiga) { create(:user) }
  let(:servidor) { Servidores::Cria.call(user: dono, semente: 3).first }
  let(:base) { "/api/v1/player/servidores/#{servidor.id}/encontros" }
  let(:estado) do
    { active: true, round: 1, currentTurnIndex: 0,
      turnOrder: [{ id: 'pc', type: 'pc', hp: 30, maxHp: 30, ac: 12, concentracao: nil },
                  { id: 'o1', type: 'npc', hp: 40, maxHp: 40, ac: 11, concentracao: nil }] }
  end
  let(:mago) { { id: 'pc', pv: 30, pvMax: 30, ca: 12, mods: { int: 3, des: 2 }, prof: 3, atributoDeConjuracao: 'int' } }
  let(:ogro) { { id: 'o1', pv: 40, pvMax: 40, ca: 11, mods: { des: -1, con: 3 }, prof: 2 } }

  before { Servidores::Eventos::Armazem.limpa! }

  def abre!
    servidor.participantes.create!(user: amiga)
    post base, params: { battle_map_id: 1, estado: estado }, headers: bearer_headers_for(dono), as: :json
    response.parsed_body['encontro']
  end

  def conjura!(encontro, corpo, quem = dono)
    post "#{base}/#{encontro['id']}/conjura", params: corpo, headers: bearer_headers_for(quem), as: :json
    response.parsed_body
  end

  def passo!(encontro, corpo)
    post "#{base}/#{encontro['id']}/passo", params: corpo, headers: bearer_headers_for(dono), as: :json
    response.parsed_body
  end

  it 'o anfitrião conjura: a semente e o contador do encontro; o servidor APLICA o dano no estado e sobe o v' do
    encontro = abre!
    entrada = { magia: 'fireball', circulo: 3, conjurador: mago, alvos: [ogro], ponto: { x: 0, y: 0 }, dados: { fila: [20] } }
    corpo = conjura!(encontro, v: 1, entrada: entrada)

    expect(response).to have_http_status(:ok)
    expect(corpo['resolucao']['dados']).to eq('inicio' => 0, 'usados' => 9) # a fila do cliente é ignorada
    dano = corpo['resolucao']['eventos'].find { |e| e['tipo'] == 'dano' }
    expect(dano).to be_present
    expect(corpo['encontro']).to include('v' => 2, 'dados' => 9)
    o1 = corpo['encontro']['estado']['turnOrder'].find { |c| c['id'] == 'o1' }
    expect(o1['hp']).to eq(40 - dano['final'])
    expect(corpo).not_to have_key('livro') # sem `livro`, o servidor não gasta

    # o passo com o v velho é recusado (409, com o v de agora); com o v novo, os dados não voltam (422)
    corpo = passo!(encontro, v: 1, dados: 9, estado: estado)
    expect(response).to have_http_status(:conflict)
    expect(corpo['encontro']['v']).to eq(2)
    passo!(encontro, v: 2, dados: 3, estado: estado)
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'o mesmo pedido de novo devolve a MESMA resolução: não rola, não aplica nem sobe o v outra vez' do
    encontro = abre!
    entrada = { magia: 'fireball', circulo: 3, conjurador: mago, alvos: [ogro], ponto: { x: 0, y: 0 } }
    primeira = conjura!(encontro, v: 1, entrada: entrada, pedido: 'abc-1')
    segunda = conjura!(encontro, v: 1, entrada: entrada, pedido: 'abc-1')

    expect(response).to have_http_status(:ok)
    expect(segunda['repetida']).to be(true)
    expect(segunda['resolucao']).to eq(primeira['resolucao'])
    expect(segunda['encontro']).to include('v' => 2, 'dados' => 9)
    o1 = segunda['encontro']['estado']['turnOrder'].find { |c| c['id'] == 'o1' }
    expect(o1['hp']).to eq(primeira['encontro']['estado']['turnOrder'].find { |c| c['id'] == 'o1' }['hp'])
  end

  it 'a Bênção: os status do núcleo e a concentração ficam no estado guardado; o passo seguinte segue do v novo' do
    encontro = abre!
    corpo = conjura!(encontro, v: 1, entrada: { magia: 'bless', circulo: 1, conjurador: mago, alvos: [mago, ogro] })

    expect(response).to have_http_status(:ok)
    pc, o1 = corpo['encontro']['estado']['turnOrder']
    expect(o1['status']).to include(include('id' => 'abencoado', 'conjurador' => 'pc'))
    expect(pc['concentracao']).to eq('bless')
    passo!(encontro, v: 2, dados: corpo['encontro']['dados'], estado: estado)
    expect(response).to have_http_status(:ok)
  end

  it 'o Raio Lunar: a zona fica no estado; o passo (que não traz zonas) a mantém enquanto o conjurador concentra' do
    encontro = abre!
    corpo = conjura!(encontro, v: 1, entrada: { magia: 'moonbeam', circulo: 2, conjurador: mago, ponto: { x: 3, y: 0 } })
    expect(response).to have_http_status(:ok)
    expect(corpo['encontro']['estado']['zonas']).to contain_exactly(include('zona' => 'raio_lunar', 'conjurador' => 'pc', 'concentracao' => true))

    concentrando = estado.deep_dup.tap { |e| e[:turnOrder][0][:concentracao] = 'Raio Lunar' }
    corpo = passo!(encontro, v: 2, dados: 0, estado: concentrando)
    expect(corpo['encontro']['estado']['zonas'].size).to eq(1)
    corpo = passo!(encontro, v: 3, dados: 0, estado: estado) # parou de concentrar: a zona cai
    expect(corpo['encontro']['estado']).not_to have_key('zonas')
  end

  context 'com o livro do sobrevivente' do
    let(:ficha) { create(:sheet, character: create(:character, user: dono)) }

    before do
      post "/api/v1/player/servidores/#{servidor.id}/vila/entrar", headers: bearer_headers_for(dono), as: :json
      @sobrevivente = create(:sobrevivente, vila: servidor.vila, user: dono)
      allow(SpellRules).to receive(:standard_slot_table).and_return(Hash.new(0).merge('1' => 1, '3' => 1))
      allow(SpellRules).to receive(:pact_magic).and_return({ level: 0, slots: 0 })
    end

    it 'gasta o espaço no servidor (o recibo do pedido) e devolve o livro; sem espaço, 422 sem rolar nada' do
      encontro = abre!
      entrada = { magia: 'fireball', circulo: 3, conjurador: mago, alvos: [ogro], ponto: { x: 0, y: 0 } }
      corpo = conjura!(encontro, v: 1, entrada: entrada, pedido: 'p-1', livro: { circulo: 3, sheet_id: ficha.id })

      expect(response).to have_http_status(:ok), corpo.to_s
      expect(corpo['livro']['espacos']).to include({ 'circulo' => 3, 'total' => 1, 'gastos' => 1 })
      expect(@sobrevivente.reload.tutorial.dig('magias', 'recibos')).to have_key('conjura-p-1')

      # o reenvio do mesmo pedido não gasta de novo
      conjura!(encontro, v: 1, entrada: entrada, pedido: 'p-1', livro: { circulo: 3, sheet_id: ficha.id })
      expect(@sobrevivente.reload.tutorial.dig('magias', 'gastos', '3')).to eq(1)

      corpo = conjura!(encontro, v: 2, entrada: entrada.merge(alvos: [ogro.merge(pv: corpo['encontro']['estado']['turnOrder'][1]['hp'])]),
                                 pedido: 'p-2', livro: { circulo: 3, sheet_id: ficha.id })
      expect(response).to have_http_status(:unprocessable_entity)
      expect(corpo['errors']).to eq('sem espaço de 3º círculo')
      expect(Servidores::Encontros.le(servidor, encontro['id'])).to include('v' => 2, 'dados' => 9)
    end

    it '403 com a ficha de outra conta' do
      encontro = abre!
      alheia = create(:sheet, character: create(:character, user: create(:user)))
      conjura!(encontro, v: 1, entrada: { magia: 'bless', circulo: 1, conjurador: mago, alvos: [mago] }, livro: { circulo: 1, sheet_id: alheia.id })
      expect(response).to have_http_status(:forbidden)
    end
  end

  it 'a conjura dada por perdida que valeu: o passo com `conjura_pendente` é recusado (409) e traz a conjura' do
    encontro = abre!
    conjura!(encontro, v: 1, entrada: { magia: 'hex', circulo: 1, escolha: 'sab', conjurador: mago, alvos: [ogro] }, pedido: 'perdida')

    corpo = passo!(encontro, v: 1, dados: 0, estado: estado, conjura_pendente: 'perdida')
    expect(response).to have_http_status(:conflict)
    expect(corpo['conjura']).to include('pedido' => 'perdida', 'v' => 2)
    expect(corpo['conjura']['resolucao']['eventos'].map { |e| e['tipo'] }).to include('status_aplicado')
    expect(corpo['encontro']['v']).to eq(2)

    # o pendente que não valeu não atrapalha o passo
    passo!(encontro, v: 2, dados: 0, estado: estado, conjura_pendente: 'outra')
    expect(response).to have_http_status(:ok)
  end

  it 'recusa quem não é anfitrião (403), o v velho (409) e o retrato que não bate com o estado guardado (422)' do
    encontro = abre!
    entrada = { magia: 'hex', circulo: 1, escolha: 'sab', conjurador: mago, alvos: [ogro] }

    conjura!(encontro, { v: 1, entrada: entrada }, amiga)
    expect(response).to have_http_status(:forbidden)

    corpo = conjura!(encontro, v: 7, entrada: entrada)
    expect(response).to have_http_status(:conflict)
    expect(corpo['encontro']['v']).to eq(1)

    corpo = conjura!(encontro, v: 1, entrada: entrada.merge(alvos: [ogro.merge(pv: 5)]))
    expect(response).to have_http_status(:unprocessable_entity)
    expect(corpo['errors']).to include('PV diferente')

    conjura!(encontro, v: 1, entrada: entrada.merge(alvos: [ogro.merge(id: 'intruso')]))
    expect(response).to have_http_status(:unprocessable_entity)
    expect(Servidores::Encontros.le(servidor, encontro['id'])).to include('v' => 1, 'dados' => 0)
  end
end
