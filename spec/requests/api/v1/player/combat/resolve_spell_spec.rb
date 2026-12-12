# frozen_string_literal: true

require 'rails_helper'

# doc 56: POST /schedules/:id/combat_combatants/:id/resolve_spell — a magia resolvida pelo núcleo das regras no servidor
RSpec.describe 'Api::V1::Player::Combat::CombatCombatantsController#resolve_spell', type: :request do
  let(:dm_role)     { Role.find_or_create_by!(name: 'DM') }
  let(:player_role) { Role.find_or_create_by!(name: 'Player') }
  let(:dm)          { create(:user, role: dm_role) }
  let(:player)      { create(:user, role: player_role) }
  let(:outsider)    { create(:user, role: player_role) }

  let(:schedule) { create(:schedule) }
  let!(:cs) { create(:combat_state, schedule: schedule, active: true, round: 1, current_turn_index: 0) }
  let!(:player_character) { create(:character, user: player, group: schedule.group) }
  let!(:caster) { create(:combat_combatant, combat_state: cs, combatable: player_character, position: 0, hp_current: 30, hp_max: 30) }
  let!(:npc_a) { create(:combat_combatant, :npc, combat_state: cs, combatable: create(:combat_npc, schedule: schedule), position: 1, hp_current: 60, hp_max: 60) }
  let!(:npc_b) { create(:combat_combatant, :npc, combat_state: cs, combatable: create(:combat_npc, schedule: schedule), position: 2, hp_current: 60, hp_max: 60) }

  let(:path) { "/api/v1/player/schedules/#{schedule.id}/combat_combatants/#{caster.id}/resolve_spell" }
  let(:stream) { SessionRealtimeChannel.stream_name_for(schedule.id) }

  it 'a Bola de Fogo do jogador na vez dele: o servidor rola, aplica o dano pelos eventos e publica spell_resolved' do
    expect {
      post path, params: { spell: 'fireball', slot_level: 3, target_ids: [npc_a.id, npc_b.id] }, headers: bearer_headers_for(player), as: :json
    }.to have_broadcasted_to(stream).with { |raw| raw.deep_stringify_keys['event'] == 'spell_resolved' }

    expect(response).to have_http_status(:ok)
    r = response.parsed_body['resolution']
    expect(r['spell']).to eq('fireball')
    expect(r['seed']).to be_a(Integer)
    expect(r['dice_used']).to eq(10) # 2 TR + 8d6
    danos = r['events'].select { |e| e['tipo'] == 'dano' }.index_by { |e| e['alvo'] }
    expect(danos.keys).to contain_exactly(npc_a.id.to_s, npc_b.id.to_s)
    expect(npc_a.reload.hp_current).to eq(60 - danos[npc_a.id.to_s]['final'])
    expect(npc_b.reload.hp_current).to eq(60 - danos[npc_b.id.to_s]['final'])
    expect(response.parsed_body['combatants'].map { |c| c['id'] }).to include(npc_a.id, npc_b.id)
  end

  it 'a Bênção: os status ficam no turn_state (nucleoStatus) e o conjurador entra em concentração' do
    ally = create(:combat_combatant, combat_state: cs, combatable: create(:character, user: player, group: schedule.group), position: 3)
    post path, params: { spell: 'bless', slot_level: 1, target_ids: [caster.id, ally.id] }, headers: bearer_headers_for(dm), as: :json

    expect(response).to have_http_status(:ok)
    expect(ally.reload.turn_state['nucleoStatus']).to include(include('id' => 'abencoado', 'conjurador' => caster.id.to_s, 'magia' => 'bless'))
    caster.reload
    expect(caster.is_concentrating).to be(true)
    expect(caster.concentration_spell).to eq('Bênção')
  end

  it 'recusa: fora da vez (403), o estranho (403), a magia fora do núcleo e a regra (422)' do
    cs.update!(current_turn_index: 1)
    post path, params: { spell: 'fireball', slot_level: 3, target_ids: [npc_a.id] }, headers: bearer_headers_for(player), as: :json
    expect(response).to have_http_status(:forbidden)

    post path, params: { spell: 'fireball', slot_level: 3, target_ids: [npc_a.id] }, headers: bearer_headers_for(outsider), as: :json
    expect(response).to have_http_status(:forbidden)

    post path, params: { spell: 'wish', slot_level: 9 }, headers: bearer_headers_for(dm), as: :json
    expect(response).to have_http_status(:unprocessable_entity)

    post path, params: { spell: 'fireball', slot_level: 2, target_ids: [npc_a.id] }, headers: bearer_headers_for(dm), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['errors'].join).to include('não serve')
    expect(npc_a.reload.hp_current).to eq(60)
  end

  it 'o Escudo é reação: o dono resolve fora da vez dele' do
    cs.update!(current_turn_index: 1)
    post path, params: { spell: 'shield', slot_level: 1, interruption: { attack: { total: 15, natural: 13 } } },
               headers: bearer_headers_for(player), as: :json

    expect(response).to have_http_status(:ok)
    fim = response.parsed_body['resolution']['events'].last
    expect(fim).to include('tipo' => 'interrupcao_resolvida', 'caAntes' => 14, 'caDepois' => 19, 'acertoMantido' => false)
    expect(caster.reload.turn_state['nucleoStatus'].map { |s| s['id'] }).to eq(['escudo_arcano'])
  end

  it 'doc 56 §11 (lote B): Curar Ferimentos cura pelo heal! (até o PV máximo) e publica o combatente' do
    caster.update!(hp_current: 10)
    post path, params: { spell: 'cure-wounds', slot_level: 1, target_ids: [caster.id] }, headers: bearer_headers_for(player), as: :json

    expect(response).to have_http_status(:ok)
    cura = response.parsed_body['resolution']['events'].find { |e| e['tipo'] == 'cura' }
    expect(cura['quantia']).to be_positive
    expect(caster.reload.hp_current).to eq([30, 10 + cura['quantia']].min)
    expect(response.parsed_body['combatants'].map { |c| c['id'] }).to include(caster.id)
  end

  context 'doc 56 §11 (lotes C a H): os eventos novos no banco da mesa' do
    it 'Vida Falsa → temp_hp; Ajuda → hp_max e hp_current; Restauração Menor → tira a condição' do
      post path, params: { spell: 'false-life', slot_level: 1, target_ids: [] }, headers: bearer_headers_for(player), as: :json
      expect(response).to have_http_status(:ok)
      temp = response.parsed_body['resolution']['events'].find { |e| e['tipo'] == 'pv_temp' }
      expect(caster.reload.temp_hp).to eq(temp['pvTempDepois'])

      post path, params: { spell: 'aid', slot_level: 2, target_ids: [npc_a.id] }, headers: bearer_headers_for(dm), as: :json
      expect(response).to have_http_status(:ok)
      max = response.parsed_body['resolution']['events'].find { |e| e['tipo'] == 'pv_max' }
      expect(npc_a.reload.hp_max).to eq(max['pvMaxDepois'])
      expect(npc_a.hp_current).to eq(max['pvDepois'])

      npc_b.update!(conditions: [{ 'id' => 'blinded' }])
      post path, params: { spell: 'lesser-restoration', slot_level: 2, target_ids: [npc_b.id] }, headers: bearer_headers_for(dm), as: :json
      expect(response).to have_http_status(:ok)
      expect(npc_b.reload.conditions).to eq([])
    end
  end

  context 'Fase 2: o espaço sai no servidor' do
    let!(:sheet) { create(:sheet, character: player_character) }

    it 'o PC com ficha gasta o espaço do círculo na mesma conjuração (e a resposta traz o runtime)' do
      post path, params: { spell: 'fireball', slot_level: 3, target_ids: [npc_a.id] }, headers: bearer_headers_for(player), as: :json

      expect(response).to have_http_status(:ok)
      expect(sheet.reload.runtime!.spell_slots_used['3'].to_i).to eq(1)
      expect(response.parsed_body['runtime']).to be_present
    end

    it 'o pacto do Bruxo gasta a chave pact; spend_slot: false não gasta (o jeito da Fase 1); a recusa não gasta' do
      post path, params: { spell: 'hex', slot_level: 1, choice: 'sab', target_ids: [npc_a.id], pact: true }, headers: bearer_headers_for(player), as: :json
      expect(response).to have_http_status(:ok)
      expect(sheet.reload.runtime!.spell_slots_used['pact'].to_i).to eq(1)

      post path, params: { spell: 'bless', slot_level: 1, target_ids: [caster.id], spend_slot: false }, headers: bearer_headers_for(player), as: :json
      expect(response).to have_http_status(:ok)
      expect(sheet.reload.runtime!.spell_slots_used['1'].to_i).to eq(0)

      post path, params: { spell: 'fireball', slot_level: 2, target_ids: [npc_a.id] }, headers: bearer_headers_for(player), as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(sheet.reload.runtime!.spell_slots_used['2'].to_i).to eq(0)
    end
  end

  it '503 quando o núcleo não está neste servidor' do
    allow(Regras::Magias).to receive(:magias).and_raise(Regras::Magias::Indisponivel, 'mini_racer ausente')
    post path, params: { spell: 'fireball', slot_level: 3, target_ids: [npc_a.id] }, headers: bearer_headers_for(dm), as: :json
    expect(response).to have_http_status(:service_unavailable)
  end
end
