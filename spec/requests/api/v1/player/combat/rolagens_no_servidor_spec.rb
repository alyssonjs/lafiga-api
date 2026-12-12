# frozen_string_literal: true

require 'rails_helper'

# Doc 32, item 2: a iniciativa e o d20 do TR da SESSÃO saem do `Dados::Rola` (selados), nunca do navegador.
RSpec.describe 'Rolagens do combate no servidor', type: :request do
  let(:dm_role)     { Role.find_or_create_by!(name: 'DM') }
  let(:player_role) { Role.find_or_create_by!(name: 'Player') }
  let(:dm)          { create(:user, role: dm_role) }
  let(:player)      { create(:user, role: player_role) }
  let(:schedule)    { create(:schedule) }
  let(:character)   { create(:character, user: player, group: schedule.group) }
  let!(:cs)         { create(:combat_state, schedule: schedule, active: true, round: 1) }
  let(:base)        { "/api/v1/player/schedules/#{schedule.id}/combat_combatants" }

  describe 'POST roll_initiative' do
    let!(:combatant) do
      create(:combat_combatant, combat_state: cs, combatable: character, position: 0, initiative: nil, initiative_bonus: 3)
    end

    it 'o dono rola UMA vez: o total é d20 + bônus, gravado e selado; a segunda dá 409' do
      post "#{base}/#{combatant.id}/roll_initiative", headers: bearer_headers_for(player), as: :json

      expect(response).to have_http_status(:ok)
      roll = response.parsed_body['roll']
      rolagem = Dados::Rolagem.find(roll['selo']['rolagem'])
      expect(rolagem.expressao).to eq('1d20+3')
      expect(roll['total']).to eq(roll['d20'] + 3)
      expect(combatant.reload.initiative).to eq(rolagem.total)

      post "#{base}/#{combatant.id}/roll_initiative", headers: bearer_headers_for(player), as: :json
      expect(response).to have_http_status(:conflict)
      expect(combatant.reload.initiative).to eq(rolagem.total)
    end

    it 'com vantagem rola 2d20 e mantém a maior' do
      post "#{base}/#{combatant.id}/roll_initiative", params: { advantage: 'advantage' },
                                                      headers: bearer_headers_for(dm), as: :json

      roll = response.parsed_body['roll']
      expect(Dados::Rolagem.find(roll['selo']['rolagem']).expressao).to eq('2d20kh1+3')
      expect(roll['d20']).to be >= roll['d20_alt']
    end
  end

  describe 'o TR pendente' do
    let(:card) { 'aoe-card-1' }
    let!(:combatant) do
      pending = {
        'saveId' => 'aoe-save', 'ability' => 'con', 'dc' => 15, 'saveBonus' => 2, 'appliedRound' => 1,
        'sourceActorKey' => '', 'sourceActorName' => 'DM', 'onFailCondition' => '', 'effectLabel' => '',
        'aoeDamage' => 10, 'aoeDamageType' => 'trovao', 'aoeHalfOnSave' => true, 'cardRollGroupId' => card,
      }
      create(:combat_combatant, combat_state: cs, combatable: character, position: 0, hp_current: 30, hp_max: 30,
                                turn_state: { 'pendingTargetSave' => pending })
    end

    it 'a fase 1 rola sem aplicar, e a resolução usa a MESMA face, ignorando o d20 do cliente' do
      post "#{base}/#{combatant.id}/roll_pending_save", params: { save_id: 'aoe-save', card_roll_group_id: card },
                                                        headers: bearer_headers_for(player), as: :json
      expect(response).to have_http_status(:ok)
      face = response.parsed_body['roll']['d20']
      expect(combatant.reload.hp_current).to eq(30)

      post "#{base}/#{combatant.id}/resolve_pending_save",
           params: { save_id: 'aoe-save', card_roll_group_id: card, d20: face == 20 ? 1 : 20 },
           headers: bearer_headers_for(player), as: :json

      expect(response).to have_http_status(:ok)
      save = response.parsed_body['save']
      expect(save['d20']).to eq(face)
      expect(save['selo']['rolagem']).to eq(Dados::Rolagem.find_by!(chave: "combate:#{cs.id}:tr:#{combatant.id}:aoe-save:#{card}").id)
    end

    it 'o TR SEM dano (só condição) também tem a fase 1 no servidor; a resolução segue exigindo dano' do
      combatant.update!(turn_state: { 'pendingTargetSave' => combatant.turn_state['pendingTargetSave'].except('aoeDamage') })

      post "#{base}/#{combatant.id}/roll_pending_save", params: { save_id: 'aoe-save', card_roll_group_id: card },
                                                        headers: bearer_headers_for(player), as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['roll']['selo']['rolagem']).to be_present

      post "#{base}/#{combatant.id}/resolve_pending_save", params: { save_id: 'aoe-save', card_roll_group_id: card },
                                                           headers: bearer_headers_for(player), as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'o card da iniciativa no feed' do
    let!(:combatant) do
      create(:combat_combatant, combat_state: cs, combatable: character, position: 0, initiative: nil, initiative_bonus: 2)
    end
    let(:feed) { "/api/v1/player/schedules/#{schedule.id}/session_feed_items/rolar" }

    it 'publica a rolagem JÁ FEITA com o selo, sem rolar de novo; quem não rolou nem é Mestre não publica' do
      post "#{base}/#{combatant.id}/roll_initiative", headers: bearer_headers_for(player), as: :json
      selo = response.parsed_body['roll']['selo']

      expect do
        post feed, params: { rolagem: { id: 'qualquer', rolagemId: selo['rolagem'], timestamp: 1, type: 'initiative',
                                        label: 'Iniciativa' } },
                   headers: bearer_headers_for(player), as: :json
      end.not_to change(Dados::Rolagem, :count)
      expect(response).to have_http_status(:ok)
      item = response.parsed_body['item'] || response.parsed_body
      expect(item['selo']['rolagem']).to eq(selo['rolagem'])
      expect(item['id']).to eq("roll-srv-#{selo['rolagem']}")

      outro = create(:user, role: player_role)
      create(:character, user: outro, group: schedule.group)
      post feed, params: { rolagem: { id: 'x', rolagemId: selo['rolagem'], timestamp: 1 } },
                 headers: bearer_headers_for(outro), as: :json
      expect(response).to have_http_status(:not_found)
    end
  end
end
