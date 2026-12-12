# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ServidorPresencaChannel, type: :channel do
  let(:dono) { create(:user) }
  let(:amiga) { create(:user) }
  let(:servidor) { Servidores::Cria.call(user: dono, semente: 3).first }

  def token_for(user) = JsonWebToken.encode(user_id: user.id)

  it 'assina só os membros e diz a quem assinou quem ele é' do
    servidor.participantes.create!(user: amiga)
    subscribe(token: token_for(amiga), servidor_id: servidor.id)
    expect(subscription).to be_confirmed
    expect(subscription).to have_stream_from("servidor_presenca_#{servidor.id}")
    expect(transmissions.last).to include('event' => 'eu', 'payload' => { 'user_id' => amiga.id })

    estranho = create(:user)
    subscribe(token: token_for(estranho), servidor_id: servidor.id)
    expect(subscription).to be_rejected
    subscribe(servidor_id: servidor.id)
    expect(subscription).to be_rejected
  end

  it 'repassa o andar com o perfil, preso ao mundo, e ignora a posição inválida' do
    subscribe(token: token_for(dono), servidor_id: servidor.id)
    stream = "servidor_presenca_#{servidor.id}"
    expect { perform :mover, x: 99_999, y: 64.25, d: 1, q: 3 }.to have_broadcasted_to(stream).with { |msg|
      expect(msg['event'] || msg[:event]).to eq('jogador_moveu')
      payload = (msg['payload'] || msg[:payload]).with_indifferent_access
      expect(payload).to include(user_id: dono.id, nome: dono.username, x: 32_000.0, y: 64.3, d: 1, q: 3)
    }
    expect { perform :mover, x: 'a', y: 10 }.not_to have_broadcasted_to(stream)
  end

  it 'o visual que o cliente manda entra no perfil, limpo (só os campos da folha, com teto)' do
    subscribe(token: token_for(dono), servidor_id: servidor.id)
    stream = "servidor_presenca_#{servidor.id}"
    itens = [{ id: 'a', refId: 'wp-longsword', name: 'Espada', category: 'weapon', slot: 'main_hand', equipped: true, lpcCores: { a: 1 }, segredo: 1 }] * 20
    perform :aparencia, custom: { 'skinColor' => 'escura' }, classe: 'fighter', subclasse: 'champion', equipamento: itens
    expect { perform :mover, x: 10, y: 10 }.to have_broadcasted_to(stream).with { |msg|
      payload = (msg['payload'] || msg[:payload]).with_indifferent_access
      expect(payload[:custom]).to eq('skinColor' => 'escura')
      expect(payload).to include(classe: 'fighter', subclasse: 'champion')
      expect(payload[:equipamento].size).to eq(16)
      expect(payload[:equipamento].first.keys).to match_array(%w[id refId name category slot equipped lpcCores])
    }
    perform :aparencia, custom: { 'x' => 'y' * 9_000 }
    expect { perform :mover, x: 10, y: 10 }.to have_broadcasted_to(stream).with { |msg|
      expect((msg['payload'] || msg[:payload]).with_indifferent_access[:custom]).to be_nil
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
    expect(transmissions.last).to include('event' => 'pong', 'payload' => { 't' => 42 })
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
