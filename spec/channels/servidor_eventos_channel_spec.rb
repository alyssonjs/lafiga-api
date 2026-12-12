# frozen_string_literal: true

require 'rails_helper'

# doc 28, MW1: o canal dos eventos do mundo (o snapshot ao assinar, a versão de 1 em 1, um stream por mapa)
RSpec.describe ServidorEventosChannel, type: :channel do
  let(:dono) { create(:user) }
  let(:amiga) { create(:user) }
  let(:servidor) { Servidores::Cria.call(user: dono, semente: 3).first }

  def token_for(user) = JsonWebToken.encode(user_id: user.id)

  before { Servidores::Eventos::Armazem.limpa! }

  it 'só os membros assinam e recebem o snapshot com a versão; o estranho e o mapa inválido são recusados' do
    servidor.participantes.create!(user: amiga)
    Servidores::Eventos.publica(servidor, 'teste', { a: 1 })
    subscribe(token: token_for(amiga), servidor_id: servidor.id)
    expect(subscription).to be_confirmed
    expect(subscription).to have_stream_from("servidor_eventos_#{servidor.id}")
    expect(transmissions.last).to include('event' => 'snapshot')
    expect(transmissions.last['payload']).to include('v' => 1, 'mapa' => 'mundo', 'eu' => amiga.id)

    subscribe(token: token_for(create(:user)), servidor_id: servidor.id)
    expect(subscription).to be_rejected
    subscribe(token: token_for(dono), servidor_id: servidor.id, mapa: 'area:../x')
    expect(subscription).to be_rejected
  end

  it 'publica com a versão de 1 em 1 por mapa, e o snapshot pedido de novo traz a atual' do
    subscribe(token: token_for(dono), servidor_id: servidor.id, mapa: 'area:vila-do-riacho')
    expect(subscription).to have_stream_from("servidor_eventos_#{servidor.id}:area:vila-do-riacho")
    stream = "servidor_eventos_#{servidor.id}:area:vila-do-riacho"
    expect { Servidores::Eventos.publica(servidor, 'coletado', { x: 1 }, conta: dono, comando: 'abc12345', mapa: 'area:vila-do-riacho') }
      .to have_broadcasted_to(stream).with { |msg|
        payload = (msg['payload'] || msg[:payload]).with_indifferent_access
        expect(payload).to include(v: 1, tipo: 'coletado', conta: dono.id, comando: 'abc12345')
      }
    Servidores::Eventos.publica(servidor, 'coletado', {}, mapa: 'area:vila-do-riacho')
    expect(Servidores::Eventos.versao(servidor, 'area:vila-do-riacho')).to eq(2)
    expect(Servidores::Eventos.versao(servidor)).to eq(0)

    perform :snapshot
    expect(transmissions.last['payload']).to include('v' => 2, 'mapa' => 'area:vila-do-riacho')
    expect { Servidores::Eventos.publica(servidor, 'Tipo Ruim', {}) }.to raise_error(ArgumentError)
  end
end
