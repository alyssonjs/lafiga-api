# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SessionPresencaChannel, type: :channel do
  let(:dm_role)     { Role.find_or_create_by!(name: 'DM') }
  let(:player_role) { Role.find_or_create_by!(name: 'Player') }
  let(:dm)          { create(:user, role: dm_role) }
  let(:player)      { create(:user, role: player_role) }
  let(:outsider)    { create(:user, role: player_role) }
  let(:schedule)    { create(:schedule) }
  let!(:ficha)      { create(:character, user: player, group: schedule.group, name: 'Lyra') }
  let(:stream)      { "session_presenca_#{schedule.id}" }

  def token_for(user) = JsonWebToken.encode(user_id: user.id)
  def payload_de(msg) = (msg['payload'] || msg[:payload]).with_indifferent_access

  it 'assina com token e avisa a sessão que entrou; sem token recusa' do
    expect { subscribe(token: token_for(player), schedule_id: "api-#{schedule.id}") }.to have_broadcasted_to(stream).with { |msg|
      expect(msg['event'] || msg[:event]).to eq('entrou')
      expect(payload_de(msg)).to include(user_id: player.id, personagem: 'Lyra', papel: 'player')
    }
    expect(subscription).to be_confirmed
    expect(transmissions.last).to include('event' => 'eu', 'payload' => { 'user_id' => player.id })

    subscribe(schedule_id: schedule.id)
    expect(subscription).to be_rejected
  end

  it 'o papel vem do servidor: mestre, jogador do grupo, observador' do
    subscribe(token: token_for(dm), schedule_id: schedule.id)
    expect { perform :estou, personagem: 'Lyra' }.to have_broadcasted_to(stream).with { |msg|
      expect(payload_de(msg)).to include(papel: 'dm', personagem: nil)
    }
    subscribe(token: token_for(outsider), schedule_id: schedule.id)
    expect { perform :estou, personagem: 'Lyra' }.to have_broadcasted_to(stream).with { |msg|
      expect(payload_de(msg)).to include(papel: 'visitor', personagem: nil)
    }
  end

  it 'o jogador só usa nome de ficha dele no grupo' do
    subscribe(token: token_for(player), schedule_id: schedule.id)
    expect { perform :estou, personagem: 'Outro Nome' }.to have_broadcasted_to(stream).with { |msg|
      expect(payload_de(msg)).to include(personagem: 'Lyra', papel: 'player')
    }
  end
end
