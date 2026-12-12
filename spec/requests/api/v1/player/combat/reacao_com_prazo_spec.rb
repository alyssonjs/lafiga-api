# frozen_string_literal: true

require 'rails_helper'

# Doc 32, item 3: a pergunta de reação tem PRAZO (estilo BG3). O servidor grava `expires_at` ao abrir; vencido, vale
# "não reagiu": o "sim" atrasado dá 409 e o "não" segue aceito.
RSpec.describe 'A reação com prazo', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:player_role)     { Role.find_or_create_by!(name: 'Player') }
  let(:attacker_user)   { create(:user, role: player_role) }
  let(:defender_user)   { create(:user, role: player_role) }
  let(:schedule)        { create(:schedule) }
  let!(:attacker_char)  { create(:character, user: attacker_user, group: schedule.group) }
  let!(:defender_char)  { create(:character, user: defender_user, group: schedule.group) }
  let!(:cs)             { create(:combat_state, schedule: schedule, active: true, round: 1, current_turn_index: 0) }
  let!(:attacker_cc) do
    create(:combat_combatant, :pc, combat_state: cs, combatable: attacker_char, position: 0, hp_current: 20, hp_max: 20)
  end
  let!(:downed_cc) do
    create(:combat_combatant, :pc, combat_state: cs, combatable: defender_char, position: 1, hp_current: 0, hp_max: 30,
                                   death_saves: { 'successes' => 0, 'failures' => 1 })
  end
  let(:base) { "/api/v1/player/schedules/#{schedule.id}/combat" }
  let(:body) do
    { interaction: { kind: 'instinctive_fortitude', source_id: defender_char.id.to_s,
                     target_ids: [defender_char.id.to_s],
                     pending_responders: [{ character_id: defender_char.id.to_s, need: 'offer_reaction',
                                            owned_by_dm: false, responded: false }],
                     instinctive_fortitude: { downed_name: 'Grog' } } }
  end

  before { put "#{base}/active_interaction", params: body, headers: bearer_headers_for(attacker_user), as: :json }

  it 'o upsert grava expires_at a 20 s, e o eco repetido não renova o prazo' do
    ai = response.parsed_body['active_interaction']
    expect(ai['deadline_seconds']).to eq(Combat::InteractionService::REACTION_DEADLINE_SECONDS)
    expect(Time.iso8601(ai['expires_at'])).to be_within(2.seconds).of(20.seconds.from_now)

    travel 5.seconds do
      put "#{base}/active_interaction", params: body.deep_merge(interaction: { id: ai['id'] }),
                                        headers: bearer_headers_for(attacker_user), as: :json
      expect(cs.reload.active_interaction['expires_at']).to eq(ai['expires_at'])
    end
  end

  it 'vencido o prazo, o "sim" dá 409 (reaction_expired) e não aplica; o "não" passa' do
    travel 21.seconds do
      post "#{base}/active_interaction/respond",
           params: { character_id: defender_char.id.to_s, instinctive_fortitude: { accept: true } },
           headers: bearer_headers_for(defender_user), as: :json
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body['code']).to eq('reaction_expired')
      expect(downed_cc.reload.hp_current).to eq(0)

      post "#{base}/active_interaction/respond",
           params: { character_id: defender_char.id.to_s, instinctive_fortitude: { decline: true } },
           headers: bearer_headers_for(defender_user), as: :json
      expect(response).to have_http_status(:ok)
    end
  end
end
