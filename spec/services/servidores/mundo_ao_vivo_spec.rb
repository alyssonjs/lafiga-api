# frozen_string_literal: true

require 'rails_helper'

# doc 28, MW3–MW6: os bichos do relógio (um evento só quando mudam), o combate com anfitrião e o snapshot
RSpec.describe 'o mundo ao vivo (doc 28, MW3–MW6)' do
  let(:dono) { create(:user) }
  let(:amiga) { create(:user) }
  let(:servidor) { Servidores::Cria.call(user: dono, semente: 3).first }
  let(:stream) { "servidor_eventos_#{servidor.id}" }

  before { Servidores::Eventos::Armazem.limpa! }

  it 'MW3: o passo dos bichos sai uma vez; a mesma lista não sai de novo, o bicho que andou sai' do
    # a casca do servidor já traz o mapa em blocos (um por servidor: o índice único)
    mapa = servidor.reload.mapa_em_blocos || create(:battle_map, :vila).tap { |m| m.update_columns(servidor_id: servidor.id) }
    mapa.update_columns(armazenamento: 'blocos')
    MapaBloco.where(battle_map: mapa, bc: 0, bl: 0).delete_all
    lobo = { 'tipo' => MapaBloco::BICHO, 'id' => 'lobo-1', 'especie' => Sobreviventes::Caca::ESPECIES.keys.first, 'estado' => 'vivo',
             'col' => 3, 'lin' => 4, 'casa_col' => 3, 'casa_lin' => 4, 'pv' => 1, 'virado' => 's' }
    bloco = MapaBloco.create!(battle_map: mapa, bc: 0, bl: 0, terreno: MapaBloco.terreno_vazio(mapa, 0, 0), objetos: [lobo])

    expect { Servidores::Bichos.publica!(mapa) }.to have_broadcasted_to(stream).with { |msg|
      payload = (msg['payload'] || msg[:payload]).with_indifferent_access
      expect(payload[:tipo]).to eq('bichos')
      expect(payload[:dados][:bichos].first.with_indifferent_access).to include(id: 'lobo-1', col: 3, lin: 4, bc: 0, bl: 0)
    }
    expect(Servidores::Bichos.publica!(mapa)).to be(false)
    bloco.update_columns(objetos: [lobo.merge('col' => 4)])
    expect(Servidores::Bichos.publica!(mapa)).to be(true)
  end

  it '(C6.2f, E1) o MW5 aberto com `caca` guarda e devolve o id do encontro da caça; um id fora do formato é ignorado' do
    estado = { 'active' => true, 'round' => 1, 'currentTurnIndex' => 0, 'turnOrder' => [{ 'id' => 'pc', 'type' => 'pc', 'hp' => 10 }] }
    e = Servidores::Encontros.abre!(servidor, dono, battle_map_id: 5, estado: estado, caca: 'enc-abc_123')
    expect(e).to include('caca' => 'enc-abc_123')
    expect(Servidores::Encontros.para_api(Servidores::Encontros.le!(servidor, e['id']))).to include('caca' => 'enc-abc_123')
    ruim = Servidores::Encontros.abre!(servidor, dono, battle_map_id: 5, estado: estado, caca: 'a b!')
    expect(ruim).not_to have_key('caca')
  end

  it 'MW5: abre com semente, o passo só do anfitrião e na versão certa, assume com o anfitrião calado e o fim confere as mortas' do
    servidor.participantes.create!(user: amiga)
    estado = { 'active' => true, 'round' => 1, 'currentTurnIndex' => 0,
               'turnOrder' => [{ 'id' => 'pc', 'type' => 'pc', 'hp' => 10 }, { 'id' => 'lobo', 'type' => 'npc', 'hp' => 7 }] }
    e = Servidores::Encontros.abre!(servidor, dono, battle_map_id: 5, estado: estado)
    expect(e).to include('anfitriao' => dono.id, 'v' => 1, 'dados' => 0, 'mapa' => 'mundo')
    expect(e['semente']).to be_a(Integer)

    Servidores::Encontros.entra!(servidor, amiga, e['id'])
    expect { Servidores::Encontros.passo!(servidor, amiga, e['id'], v: 1, estado: estado, dados: 1) }
      .to raise_error(Servidores::Encontros::Recusa) { |r| expect(r.status).to eq(:forbidden) }
    morto = estado.merge('turnOrder' => [estado['turnOrder'][0], { 'id' => 'lobo', 'type' => 'npc', 'hp' => 0 }])
    expect(Servidores::Encontros.passo!(servidor, dono, e['id'], v: 1, estado: morto, dados: 2)).to include('v' => 2, 'dados' => 2)
    expect { Servidores::Encontros.passo!(servidor, dono, e['id'], v: 1, estado: morto, dados: 2) }
      .to raise_error(Servidores::Encontros::Recusa) { |r| expect(r.status).to eq(:conflict) }

    expect { Servidores::Encontros.assume!(servidor, amiga, e['id']) }.to raise_error(Servidores::Encontros::Recusa)
    assumido = Servidores::Encontros.assume!(servidor, amiga, e['id'], agora: Time.current + 20)
    expect(assumido).to include('anfitriao' => amiga.id, 'v' => 3, 'dados' => 2)

    expect(Servidores::Eventos.snapshot(servidor)[:estado][:encontros].map { |x| x['id'] }).to eq([e['id']])
    fim = Servidores::Encontros.fim!(servidor, amiga, e['id'], como: 'vitoria', mortas: %w[lobo pc])
    expect(fim).to include(mortas: ['lobo'], recusadas: ['pc'])
    expect(Servidores::Encontros.le(servidor, e['id'])).to be_nil
    expect(Servidores::Eventos.snapshot(servidor)[:estado][:encontros]).to eq([])
  end

  it '(doc 54 §11 B3) o fim recusa a morta que não cabe no teto do tempo (o PV maior visto conta, mesmo de quem entrou depois)' do
    agora = Time.current
    estado = { 'active' => true, 'round' => 1, 'currentTurnIndex' => 0, 'turnOrder' => [{ 'id' => 'pc', 'type' => 'pc', 'hp' => 10 }] }
    e = Servidores::Encontros.abre!(servidor, dono, battle_map_id: 5, estado: estado, agora: agora)
    vivos = estado.merge('turnOrder' => [estado['turnOrder'][0], { 'id' => 'lobo', 'type' => 'npc', 'hp' => 7 },
                                         { 'id' => 'drago', 'type' => 'npc', 'hp' => 500 }])
    Servidores::Encontros.passo!(servidor, dono, e['id'], v: 1, estado: vivos, dados: 1, agora: agora)
    mortos = vivos.merge('turnOrder' => vivos['turnOrder'].map { |c| c['type'] == 'npc' ? c.merge('hp' => 0) : c })
    Servidores::Encontros.passo!(servidor, dono, e['id'], v: 2, estado: mortos, dados: 2, agora: agora + 2)
    fim = Servidores::Encontros.fim!(servidor, dono, e['id'], como: 'vitoria', mortas: %w[lobo drago], agora: agora + 2)
    expect(fim).to include(mortas: ['lobo'], recusadas: ['drago'])
  end

  it 'M-05: com o encontro travado por outro pedido, o passo é 409; a recusa dentro da trava a devolve' do
    stub_const('Servidores::Encontros::ESPERA_DA_TRAVA_S', 0.05)
    estado = { 'active' => true, 'turnOrder' => [{ 'id' => 'pc', 'type' => 'pc', 'hp' => 10 }] }
    e = Servidores::Encontros.abre!(servidor, dono, battle_map_id: 5, estado: estado)
    chave = Servidores::Encontros.chave(servidor.id, e['id'])

    expect(Servidores::Eventos::Armazem.set_nx("#{chave}/trava", 'outro', ex: 5)).to be(true)
    expect { Servidores::Encontros.passo!(servidor, dono, e['id'], v: 1, estado: estado, dados: 0) }
      .to raise_error(Servidores::Encontros::Recusa) { |r| expect(r.status).to eq(:conflict) }
    expect(Servidores::Eventos::Armazem.del_se("#{chave}/trava", 'outro')).to be(true)

    expect { Servidores::Encontros.passo!(servidor, amiga, e['id'], v: 1, estado: estado, dados: 0) }.to raise_error(Servidores::Encontros::Recusa)
    expect(Servidores::Encontros.passo!(servidor, dono, e['id'], v: 1, estado: estado, dados: 0)).to include('v' => 2)
  end

  it 'M-05: o Armazem reserva (set_nx), devolve só a própria trava (del_se) e guarda o hash da presença' do
    a = Servidores::Eventos::Armazem
    expect(a.set_nx('k', '1', ex: 5)).to be(true)
    expect(a.set_nx('k', '2', ex: 5)).to be(false)
    expect(a.del_se('k', '2')).to be(false)
    expect(a.get('k')).to eq('1')
    expect(a.del_se('k', '1')).to be(true)
    expect(a.get('k')).to be_nil
    expect(a.com_trava('t') { :feito }).to eq(:feito)
    expect(a.set_nx('t/trava', 'x', ex: 5)).to be(true)

    a.hset('h', 7, '{"x":1}', ex: 60)
    a.hset('h', 8, '{"x":2}', ex: 60)
    a.hdel('h', 7)
    expect(a.hgetall('h')).to eq('8' => '{"x":2}')
  end

  it 'MW6: o snapshot leva o relógio do servidor, também nas áreas' do
    snap = Servidores::Eventos.snapshot(servidor, 'area:vila-do-riacho')
    relogio = snap[:estado][:relogio]
    expect(relogio).to include(:ancora, :agora_servidor, :minuto) if servidor.mundo
    expect(snap[:estado]).to have_key(:encontros)
  end
end
