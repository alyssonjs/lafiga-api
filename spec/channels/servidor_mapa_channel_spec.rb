# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ServidorMapaChannel, type: :channel do
  let(:dono) { create(:user) }
  let(:amiga) { create(:user) }
  let(:servidor) { Servidores::Cria.call(user: dono, semente: 3).first }

  def token_for(user) = JsonWebToken.encode(user_id: user.id)

  it 'assina o dono e quem entrou no servidor' do
    servidor.participantes.create!(user: amiga)
    [dono, amiga].each do |quem|
      subscribe(token: token_for(quem), servidor_id: servidor.id)
      expect(subscription).to be_confirmed
      expect(subscription).to have_stream_from("servidor_mapa_#{servidor.id}")
    end
  end

  it 'recusa quem não está no servidor, sem token e o servidor que não existe' do
    subscribe(token: token_for(amiga), servidor_id: servidor.id)
    expect(subscription).to be_rejected
    subscribe(servidor_id: servidor.id)
    expect(subscription).to be_rejected
    subscribe(token: token_for(dono), servidor_id: 999_999)
    expect(subscription).to be_rejected
  end
end
