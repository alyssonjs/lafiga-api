# frozen_string_literal: true

## Sheets::HpBroadcaster
##
## Avisa a mesa quando o HP de uma ficha muda (`hp_current`, `hp_max`, `temp_hp`).
##
## Por que existe (09/12): o Mestre mudava o HP do jogador pela ficha e o PATCH
## de `sheets#update` era MUDO — o jogador só via o HP novo ao recarregar, e os
## aliados nunca viam. Vai pelo mesmo stream do combate (`SessionRealtimeChannel`)
## das sessões em que o personagem está, como o `Sheets::Runtime::Broadcaster`.
##
## Evento: `sheet_hp_changed`
## Payload: { sheet_id, character_id, hp_current, hp_max, temp_hp }
module Sheets
  class HpBroadcaster
    EVENT = 'sheet_hp_changed'
    CAMPOS = %w[hp_current hp_max temp_hp].freeze

    class << self
      def broadcast_change(sheet)
        return if sheet.nil? || sheet.character_id.blank?

        payload = {
          sheet_id: sheet.id,
          character_id: sheet.character_id,
          hp_current: sheet.hp_current,
          hp_max: sheet.hp_max,
          temp_hp: sheet.temp_hp
        }
        schedule_ids_for(sheet).map { |sid| emit(sid, payload) }
      end

      private

      # Só as sessões ainda vivas acordam; as encerradas não têm quem ouvir.
      def schedule_ids_for(sheet)
        Schedule
          .joins(:schedule_characters)
          .where(schedule_characters: { character_id: sheet.character_id })
          .where.not(status: %i[completed cancelled])
          .distinct
          .pluck(:id)
      end

      def emit(schedule_id, payload)
        envelope = {
          event: EVENT,
          payload: payload,
          emitted_at: Time.current.iso8601,
          event_id: SecureRandom.uuid
        }
        ActionCable.server.broadcast(SessionRealtimeChannel.stream_name_for(schedule_id), envelope)
        envelope
      rescue StandardError => e
        # Tempo real é melhoria: o HP já foi gravado.
        Rails.logger.error("[Sheets::HpBroadcaster] #{e.class}: #{e.message}")
        nil
      end
    end
  end
end
