# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ServidorPresencaChannel, type: :channel do
  include ActiveSupport::Testing::TimeHelpers

  let(:dono) { create(:user) }
  let(:amiga) { create(:user) }
  let(:servidor) { Servidores::Cria.call(user: dono, semente: 3).first }

  def token_for(user) = JsonWebToken.encode(user_id: user.id)
  def payload_de(msg) = (msg['payload'] || msg[:payload]).with_indifferent_access
  def evento_de(msg) = msg['event'] || msg[:event]

  before { Servidores::Eventos::Armazem.limpa! }

  it 'assina só os membros e diz a quem assinou quem ele é' do
    servidor.participantes.create!(user: amiga)
    subscribe(token: token_for(amiga), servidor_id: servidor.id)
    expect(subscription).to be_confirmed
    expect(subscription).to have_stream_from("servidor_presenca_#{servidor.id}")
    expect(transmissions).to include(a_hash_including('event' => 'eu', 'payload' => { 'user_id' => amiga.id }))

    estranho = create(:user)
    subscribe(token: token_for(estranho), servidor_id: servidor.id)
    expect(subscription).to be_rejected
    subscribe(servidor_id: servidor.id)
    expect(subscription).to be_rejected
  end

  it 'repassa o andar ENXUTO (sem o perfil: M-03), preso ao mundo, e ignora a posição inválida' do
    subscribe(token: token_for(dono), servidor_id: servidor.id)
    stream = "servidor_presenca_#{servidor.id}"
    expect { perform :mover, x: 99_999, y: 64.25, d: 1, q: 3 }.to have_broadcasted_to(stream).with { |msg|
      expect(evento_de(msg)).to eq('jogador_moveu')
      expect(payload_de(msg)).to include(user_id: dono.id, x: 32_000.0, y: 64.3, d: 1, q: 3)
      expect(payload_de(msg)).not_to have_key(:nome)
    }
    expect { perform :mover, x: 'a', y: 10 }.not_to have_broadcasted_to(stream)
  end

  it 'quem assina publica o perfil e recebe quem já está no mapa, com a última amostra (M-02)' do
    servidor.participantes.create!(user: amiga)
    stream = "servidor_presenca_#{servidor.id}"
    subscribe(token: token_for(dono), servidor_id: servidor.id)
    perform :mover, x: 300, y: 200, d: 3, q: 2, s: 9

    expect { subscribe(token: token_for(amiga), servidor_id: servidor.id) }.to have_broadcasted_to(stream).with { |msg|
      expect(evento_de(msg)).to eq('jogador_perfil')
      expect(payload_de(msg)).to include(user_id: amiga.id, nome: amiga.username)
    }
    presentes = transmissions.select { |m| m['event'] == 'presentes' }.last
    contas = presentes['payload']['contas']
    expect(contas.size).to eq(1)
    expect(contas.first).to include('user_id' => dono.id, 'nome' => dono.username, 'x' => 300.0, 'y' => 200.0, 'd' => 3, 'q' => 2, 's' => 9)
    expect(contas.first).not_to have_key('em')
  end

  it 'a amostra velha não entra no presentes; quem saiu também não' do
    servidor.participantes.create!(user: amiga)
    subscribe(token: token_for(dono), servidor_id: servidor.id)
    perform :mover, x: 300, y: 200
    travel(ServidorPresencaChannel::PRESENCA_VIVA_S + 1) do
      subscribe(token: token_for(amiga), servidor_id: servidor.id)
      expect(transmissions.select { |m| m['event'] == 'presentes' }.last['payload']['contas']).to eq([])
    end
  end

  it 'o visual que o cliente manda entra no perfil, limpo (só os campos da folha, com teto)' do
    subscribe(token: token_for(dono), servidor_id: servidor.id)
    stream = "servidor_presenca_#{servidor.id}"
    itens = [{ id: 'a', refId: 'wp-longsword', name: 'Espada', category: 'weapon', slot: 'main_hand', equipped: true, lpcCores: { a: 1 }, segredo: 1 }] * 20
    visual = { custom: { 'skinColor' => 'escura' }, classe: 'fighter', subclasse: 'champion', equipamento: itens }
    expect { perform :aparencia, **visual }.to have_broadcasted_to(stream).with { |msg|
      expect(evento_de(msg)).to eq('jogador_perfil')
      payload = payload_de(msg)
      expect(payload[:custom]).to eq('skinColor' => 'escura')
      expect(payload).to include(classe: 'fighter', subclasse: 'champion')
      expect(payload[:equipamento].size).to eq(16)
      expect(payload[:equipamento].first.keys).to match_array(%w[id refId name category slot equipped lpcCores])
    }
    # o mesmo visual de novo (o cliente reenvia a cada 10 s) não publica nada
    expect { perform :aparencia, **visual }.not_to have_broadcasted_to(stream)
    expect { perform :aparencia, custom: { 'x' => 'y' * 9_000 } }.to have_broadcasted_to(stream).with { |msg|
      expect(payload_de(msg)[:custom]).to be_nil
    }
  end

  it 'descarta a sequência repetida, leva o relógio de quem mandou e marca o salto (doc 28, M1)' do
    subscribe(token: token_for(dono), servidor_id: servidor.id)
    stream = "servidor_presenca_#{servidor.id}"
    pega = ->(msg) { (msg['payload'] || msg[:payload]).with_indifferent_access }
    expect { perform :mover, x: 100, y: 100, s: 5, t: 1234.6 }.to have_broadcasted_to(stream).with { |msg|
      expect(pega.(msg)).to include(s: 5, t: 1235)
      expect(pega.(msg)).not_to have_key(:salto)
    }
    expect { perform :mover, x: 101, y: 100, s: 5 }.not_to have_broadcasted_to(stream)
    expect { perform :mover, x: 110, y: 100, s: 6 }.to have_broadcasted_to(stream).with { |msg| expect(pega.(msg)).not_to have_key(:salto) }
    expect { perform :mover, x: 5_000, y: 100, s: 7 }.to have_broadcasted_to(stream).with { |msg| expect(pega.(msg)[:salto]).to be(true) }
  end

  it 'devolve o pong só a quem pingou' do
    subscribe(token: token_for(dono), servidor_id: servidor.id)
    expect { perform :ping, t: 42 }.not_to have_broadcasted_to("servidor_presenca_#{servidor.id}")
    expect(transmissions.last).to include('event' => 'pong', 'payload' => a_hash_including('t' => 42))
    expect(transmissions.last['payload']['s']).to be_within(5_000).of(Time.current.to_f * 1000)
  end

  it 'o mapa separa o stream: a área só vê a área; sem mapa, o mundo de sempre; o mapa inválido recusa (doc 28, MA)' do
    subscribe(token: token_for(dono), servidor_id: servidor.id, mapa: 'area:vila-do-riacho')
    expect(subscription).to be_confirmed
    area = "servidor_presenca_#{servidor.id}:area:vila-do-riacho"
    expect(subscription).to have_stream_from(area)
    expect { perform :mover, x: 10, y: 10 }.to have_broadcasted_to(area)
    expect { perform :mover, x: 20, y: 10 }.not_to have_broadcasted_to("servidor_presenca_#{servidor.id}")

    subscribe(token: token_for(dono), servidor_id: servidor.id, mapa: 'mundo')
    expect(subscription).to have_stream_from("servidor_presenca_#{servidor.id}")
    subscribe(token: token_for(dono), servidor_id: servidor.id, mapa: 'area:../x')
    expect(subscription).to be_rejected
  end
end
