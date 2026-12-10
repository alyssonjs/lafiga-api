# frozen_string_literal: true

require 'rails_helper'

# O HP mudado na ficha (pelo Mestre ou pelo jogador) chega à mesa na hora (09/12).
RSpec.describe Sheets::HpBroadcaster do
  let(:sheet) { create(:sheet, hp_max: 44, hp_current: 44) }
  let(:schedule) { create(:schedule) }
  let(:stream) { SessionRealtimeChannel.stream_name_for(schedule.id) }

  before { ScheduleCharacter.create!(schedule: schedule, character: sheet.character, status: :confirmed) }

  it 'avisa a sessão do personagem quando o HP muda' do
    expect { sheet.update!(hp_current: 24) }.to have_broadcasted_to(stream).with(
      hash_including(
        event: 'sheet_hp_changed',
        payload: hash_including(character_id: sheet.character_id, hp_current: 24, hp_max: 44)
      )
    )
  end

  it 'não avisa quando o HP não muda' do
    expect { sheet.update!(str: 18) }.not_to have_broadcasted_to(stream)
  end
end
