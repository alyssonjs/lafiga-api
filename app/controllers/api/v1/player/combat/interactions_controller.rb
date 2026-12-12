module Api::V1::Player::Combat
  # Endpoints da INTERAÇÃO DE COMBATE activa (Fase 1 — disputa Empurrar/Agarrar).
  # A interação vive em `CombatState#active_interaction` (jsonb, 1:1 com Schedule)
  # e é sincronizada via ActionCable no mesmo `state_changed` que já propaga
  # `movement_ledger`/estado — assim o cliente do DEFENSOR recebe o prompt em
  # tempo real e filtra `pending_responders` localmente.
  #
  #   PUT    /schedules/:schedule_id/combat/active_interaction          # upsert (atacante propõe / rolou)
  #   POST   /schedules/:schedule_id/combat/active_interaction/respond  # defensor responde (defender_roll)
  #   DELETE /schedules/:schedule_id/combat/active_interaction          # clear (resolveu / cancelou)
  #
  # Leitura: já sai em `GET .../combat_state` (serializer `active_interaction`).
  # Mutação:
  #   - DM da mesa / mestre da plataforma / dono da campanha; OU
  #   - o jogador dono de um Character envolvido (source no upsert / character_id
  #     no respond). NPCs (`owned_by_dm`) sempre pelo DM.
  class InteractionsController < BaseController
    before_action :set_combat_state
    before_action :ensure_active_combat!, only: [:upsert, :respond]
    around_action :trace_realtime_interaction_command, only: [:upsert, :respond, :clear]

    # PUT — corpo: { interaction: { kind:'contest', source_id, target_ids:[...],
    #   label?, attacker_roll? { total, ... }, pending_defender_owned_by_dm? } }
    def upsert
      ip = interaction_params
      if ip['kind'].to_s == ::Combat::InteractionService::KIND_HOSTILE_CASTING && truthy(ip['discover_reactors'])
        return forbidden! unless authorized_hostile_casting_source?(ip['source_id'])

        ip = enrich_hostile_casting_reactors(ip)
        if Array(ip['target_ids']).empty?
          # Ninguém pode interromper: a conjuração segue. Mas se alguém FOI
          # checado e caiu só por economia, a mesa precisa saber — senão o cast
          # passa direto e a feature parece quebrada (19/08).
          log_distracting_chord_unavailable(@hostile_casting_blocked, ip)
          return render json: { active_interaction: nil }, status: :ok
        end
      end
      payload =
        case ip['kind'].to_s
        when ::Combat::InteractionService::KIND_OPPORTUNITY_ATTACK
          ::Combat::InteractionService.build_opportunity_attack(ip)
        when ::Combat::InteractionService::KIND_HOSTILE_CASTING
          ::Combat::InteractionService.build_hostile_casting(ip)
        when ::Combat::InteractionService::KIND_TARGET_CONSENT
          ::Combat::InteractionService.build_target_consent(ip)
        when ::Combat::InteractionService::KIND_INSTINCTIVE_FORTITUDE
          ::Combat::InteractionService.build_instinctive_fortitude(ip)
        when ::Combat::InteractionService::KIND_PROTECTIVE_SWAP
          ::Combat::InteractionService.build_protective_swap(ip)
        when ::Combat::InteractionService::KIND_TRIBE_DEFENDER
          ::Combat::InteractionService.build_tribe_defender(ip)
        when ::Combat::InteractionService::KIND_COMBAT_INSPIRATION_AC
          ::Combat::InteractionService.build_combat_inspiration_ac(ip)
        when ::Combat::InteractionService::KIND_STRONG_PERSONALITY
          ::Combat::InteractionService.build_strong_personality(ip)
        else
          ::Combat::InteractionService.build_contest(ip)
        end
      return render(json: { errors: 'interaction inválida' }, status: :unprocessable_entity) if payload.nil?

      return forbidden! unless authorized_to_initiate?(payload)

      @combat_state.set_active_interaction!(payload)
      @combat_state.reload
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # POST :respond — corpo: { character_id, defender_roll: { skill, total, ... },
    #   attacker_roll? }. O responder deve estar em `pending_responders` e ainda
    #   não ter respondido.
    def respond
      current = @combat_state.active_interaction
      return render(json: { error: 'nenhuma interação activa' }, status: :unprocessable_entity) if current.blank?

      return forbidden! unless authorized_to_respond?(current, respond_params)

      # Doc 32, item 3: vencido o prazo da reação, vale "não reagiu". O "sim"
      # atrasado é recusado; o "não" segue (é o que o front manda ao zerar).
      if ::Combat::InteractionService.reaction_deadline_expired?(current) &&
         ::Combat::InteractionService.accepting_response?(current, respond_params)
        return render(json: { error: 'o prazo da reação acabou: vale "não reagiu"', code: 'reaction_expired' },
                      status: :conflict)
      end

      return respond_opportunity_attack(current) if current['kind'] == ::Combat::InteractionService::KIND_OPPORTUNITY_ATTACK
      return respond_hostile_casting(current) if current['kind'] == ::Combat::InteractionService::KIND_HOSTILE_CASTING
      return respond_target_consent(current) if current['kind'] == ::Combat::InteractionService::KIND_TARGET_CONSENT
      return respond_instinctive_fortitude(current) if current['kind'] == ::Combat::InteractionService::KIND_INSTINCTIVE_FORTITUDE
      return respond_protective_swap(current) if current['kind'] == ::Combat::InteractionService::KIND_PROTECTIVE_SWAP
      return respond_tribe_defender(current) if current['kind'] == ::Combat::InteractionService::KIND_TRIBE_DEFENDER
      if current['kind'] == ::Combat::InteractionService::KIND_COMBAT_INSPIRATION_AC
        return respond_combat_inspiration_ac(current)
      end
      if current['kind'] == ::Combat::InteractionService::KIND_STRONG_PERSONALITY
        return respond_strong_personality(current)
      end

      next_payload, err = ::Combat::InteractionService.apply_response(current, respond_params)
      if err
        return render(json: { error: respond_error_message(err) }, status: respond_error_status(err))
      end

      @combat_state.set_active_interaction!(next_payload)
      @combat_state.reload
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # DELETE — limpa a interação activa (resolvida/cancelada). Idempotente:
    # devolve 200 com `null` mesmo se já estava vazia.
    def clear
      return forbidden! unless authorized_to_clear?

      @combat_state&.clear_active_interaction!
      @combat_state&.reload
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context) if @combat_state
      render json: { active_interaction: @combat_state&.active_interaction }, status: :ok
    end

    private

    def trace_realtime_interaction_command
      @realtime_interaction_started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @realtime_interaction_kind = interaction_kind_for_trace
      @realtime_interaction_id = interaction_id_for_trace
      emit_realtime_interaction_trace(stage: 'command_received', outcome: 'pending')

      yield

      if response.status.to_i.between?(200, 299)
        # Um retry idempotente também devolve 2xx, mas pode não persistir nada
        # novo. O broadcast correlacionado registra a publicação quando houver.
        emit_realtime_interaction_trace(stage: 'command_acknowledged', outcome: 'succeeded')
      else
        emit_realtime_interaction_trace(
          stage: 'command_rejected',
          outcome: 'rejected',
          error_class: "http_#{response.status}",
        )
      end
    rescue StandardError => e
      emit_realtime_interaction_trace(
        stage: 'command_failed',
        outcome: 'failed',
        error_class: e.class.name,
      )
      raise
    end

    def realtime_interaction_context
      @realtime_interaction_context ||= Realtime::Telemetry.request_context(request)
    end

    def realtime_broadcast_context
      {
        command_id: realtime_interaction_context[:command_id],
        client_id: realtime_interaction_context[:client_id],
      }
    end

    def interaction_kind_for_trace
      kind = params.dig(:interaction, :kind).presence || @combat_state&.active_interaction&.dig('kind')
      Realtime::Telemetry.identifier(kind)
    end

    def interaction_id_for_trace
      candidate = params.dig(:interaction, :id).presence || @combat_state&.active_interaction&.dig('id')
      Realtime::Telemetry.identifier(candidate)
    end

    def current_interaction_id_for_trace
      @realtime_interaction_id || Realtime::Telemetry.identifier(@combat_state&.active_interaction&.dig('id'))
    end

    def emit_realtime_interaction_trace(stage:, outcome:, error_class: nil)
      interaction_id = current_interaction_id_for_trace
      event_type = ['interaction', action_name, @realtime_interaction_kind].compact.join('.')
      started_at = @realtime_interaction_started_at || Process.clock_gettime(Process::CLOCK_MONOTONIC)

      Realtime::Telemetry.emit(
        stage: stage,
        domain: 'combat',
        event_type: event_type,
        command_id: realtime_interaction_context[:command_id],
        client_id: realtime_interaction_context[:client_id],
        aggregate_type: interaction_id ? 'active_interaction' : 'schedule',
        aggregate_id: interaction_id || @schedule&.id,
        actor_id: @current_user&.id,
        duration_ms: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000.0,
        outcome: outcome,
        error_class: error_class,
      )
    end

    def set_combat_state
      @combat_state = @schedule&.combat_state
    end

    def ensure_active_combat!
      return if @combat_state&.active?

      render json: { error: 'combat não está activo' }, status: :unprocessable_entity
    end

    def interaction_params
      params.require(:interaction).permit(
        :id, :kind, :source_id, :label, :pending_defender_owned_by_dm, :discover_reactors,
        target_ids: [],
        pending_responders: [:character_id, :need, :owned_by_dm, :responded],
        attacker_roll: [:total, :formula, :advantage, :skill, :roll_group_id, :natural20, :natural1, { dice: [] }],
        contest: [attacker_roll: [:total, :formula, :advantage, :skill, :roll_group_id, :natural20, :natural1, { dice: [] }]],
        opportunity_attack: [
          :mover_token_id, :mover_name, :mover_combatant_id,
          :reactor_token_id, :reactor_name,
          :ignores_disengage, :oa_at_disadvantage,
          :mover_from_col, :mover_from_row,
          queued_reactions: [
            :reactor_token_id, :reactor_name, :mover_token_id, :mover_name,
          ],
          # `attacks`/`npc_attacks` são listas de hashes descritivos (estrutura
          # aninhada como o `contest`); puxamos o conteúdo cru de forma segura
          # via `permitted_opportunity_attack_lists` (permit não cobre array de
          # hash arbitrário). Allowlist estrita aqui; o service só repassa hashes.
        ],
        # Conjuração hostil (Frustrar Conjuração): bloco descritivo do cast.
        hostile_casting: [
          :caster_id, :caster_name, :spell_name, :spell_level, :dc, :hostile,
          :caster_save_bonus, :held_cast, :held_by_client_id,
          { reactors: {} },
        ],
        # Consentimento de alvo (magia voluntária/benéfica): bloco descritivo.
        target_consent: [:caster_id, :caster_name, :spell_name, :beneficial, :auto_refuse],
        # Fortitude Instintiva (Furioso Imortal L14): bloco descritivo (nome do caído).
        instinctive_fortitude: [:downed_name],
        # Fúria Protetora: Trocar de Lugar (Protetor Tribal L3): tokens/chars do
        # swap + metadados do ataque melee interposto.
        protective_swap: [
          :reactor_char_id, :ally_char_id, :ally_owned_by_dm,
          :attacker_token_id, :ally_token_id, :reactor_token_id,
          attack_meta: [:name, :caster_name, :bonus, :damage, :damage_type],
        ],
        # Defensor da Tribo (Protetor Tribal L10): chars/tokens do guardião + aliado caído.
        tribe_defender: [
          :defender_char_id, :ally_char_id, :ally_owned_by_dm,
          :defender_token_id, :ally_token_id, :downed_name,
        ],
        # Inspiração em Combate: CA (Bardo, Colégio da Bravura L3) — alvo, dado
        # congelado, CA base e o card do ataque a repor.
        combat_inspiration_ac: [
          :target_char_id, :die, :base_ac, :attacker_name, :target_name,
          :attack_name, :attack_roll_total, :roll_group_id,
        ],
        # Personalidade Forte (Bardo, Virtuosismo L3) — quem resistiu e quem
        # tentou amedrontar. UM agressor: a reação é decidida na hora.
        strong_personality: [
          :bard_char_id, :aggressor_combatant_id, :bard_name, :aggressor_name,
          :effect_label,
        ],
      ).to_h.tap do |p|
        lists = permitted_opportunity_attack_lists
        p[:opportunity_attack] = (p[:opportunity_attack] || {}).merge(lists) if lists.present?
      end
    end

    def enrich_hostile_casting_reactors(input)
      payload = input.deep_stringify_keys
      caster = resolve_combatant_by_identity(payload['source_id'])
      evaluation = ::Combat::DistractingChordCandidates.evaluate(
        schedule: @schedule,
        combat_state: @combat_state,
        caster: caster,
      )
      candidates = evaluation[:eligible]
      # Guardado para o log de "por que não abriu" quando ninguém sobra.
      @hostile_casting_blocked = evaluation[:blocked]

      hostile = Hash(payload['hostile_casting']).deep_stringify_keys
      existing_reactors = Hash(hostile['reactors']).deep_stringify_keys
      # O servidor substitui toda entrada de Virtuosismo declarada pelo cliente.
      # Metadados das outras famílias permanecem para compatibilidade do fluxo
      # manual de Frustrar Conjuração.
      reactors = existing_reactors.reject { |_id, meta| Hash(meta)['family'].to_s == 'virtuoso' }
      candidates.each do |candidate|
        reactors[candidate[:character_id]] = {
          'family' => 'virtuoso',
          'name' => candidate[:name],
          'dc' => candidate[:dc],
          'die' => candidate[:die],
        }
      end

      preserved_ids = Array(payload['target_ids']).map(&:to_s).select do |id|
        Hash(existing_reactors[id])['family'].to_s != 'virtuoso'
      end
      target_ids = (preserved_ids + candidates.map { |candidate| candidate[:character_id] }).uniq
      existing_pending = Array(payload['pending_responders']).index_by { |row| Hash(row)['character_id'].to_s }
      candidate_by_id = candidates.index_by { |candidate| candidate[:character_id] }

      payload['target_ids'] = target_ids
      payload['pending_responders'] = target_ids.map do |character_id|
        existing = Hash(existing_pending[character_id]).deep_stringify_keys
        candidate = candidate_by_id[character_id]
        {
          'character_id' => character_id,
          'need' => 'offer_reaction',
          'owned_by_dm' => candidate ? candidate[:owned_by_dm] : truthy(existing['owned_by_dm']),
          'responded' => false,
        }
      end
      payload['hostile_casting'] = hostile.merge('reactors' => reactors)
      payload
    end

    # `attacks`/`npc_attacks` vêm como arrays de hash livres (riders/parcelas de
    # dano que o front monta). `permit` não modela array de hash arbitrário sem
    # listar chaves, então puxamos o conteúdo cru e deixamos a normalização
    # estrita (só hashes) para o `InteractionService`.
    def permitted_opportunity_attack_lists
      oa = params.dig(:interaction, :opportunity_attack)
      return {} if oa.blank?

      out = {}
      %i[attacks npc_attacks].each do |key|
        raw = oa[key]
        next if raw.blank?

        arr = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h.values : Array(raw)
        out[key] = Array(arr).map { |h| h.respond_to?(:to_unsafe_h) ? h.to_unsafe_h : h }
      end
      out
    end

    def respond_params
      params.permit(
        :character_id, :defender_skill,
        defender_roll: [:total, :formula, :advantage, :skill, :roll_group_id, :natural20, :natural1, { dice: [] }],
        attacker_roll: [:total, :formula, :advantage, :skill, :roll_group_id, :natural20, :natural1, { dice: [] }],
        # `damage_type`/`magical` habilitam mitigação tipada + Heavy Armor Master
        # no dano do OA (aplicado server-side). Opcionais — ausentes → dano cheio.
        opportunity_attack: [:damage, :ignored, :hit, :damage_type, :magical, :commit, :swap_applied, roll: [:total]],
        # Frustrar Conjuração: fase 1 (reator) `frustrate`/`ignored`; fase 2 (Mestre) `saved`.
        hostile_casting: [:frustrate, :ignored, :saved, :distracting_chord, :die_roll],
        # Consentimento de alvo: o dono do PC `accept` ou `refuse`.
        target_consent: [:accept, :refuse],
        # Personalidade Forte: o dono do Bardo `accept` (gasta a reação e
        # desmoraliza) ou `decline` (nada é consumido).
        strong_personality: [:accept, :decline],
        # Fortitude Instintiva: o dono do PC caído `accept` (entra em fúria/1 PV) ou `decline`.
        instinctive_fortitude: [:accept, :decline],
        # Fúria Protetora: Trocar de Lugar — Protetor (fase 1) e aliado (fase 2)
        # respondem `accept`/`decline`.
        protective_swap: [
          :accept, :decline,
          :reactor_char_id, :reactor_owned_by_dm,
          :ally_char_id, :ally_owned_by_dm,
          :attacker_token_id, :ally_token_id, :reactor_token_id,
          :reactor_from_col, :reactor_from_row,
          :ally_from_col, :ally_from_row,
          attack_meta: [:name, :caster_name, :bonus, :damage, :damage_type],
        ],
        # Defensor da Tribo: o Defensor `accept` (move + protege) ou `decline`.
        tribe_defender: [:accept, :decline],
        # Inspiração em Combate: CA — o alvo `accept` (manda o `die_roll` que
        # rolou) ou `decline`.
        combat_inspiration_ac: [:accept, :decline, :die_roll],
      ).to_h
    end

    # Quem pode iniciar/limpar: DM da mesa OU dono de um PC `source` da interação.
    #
    # Exceção `opportunity_attack`: o DISPARO vem de QUEM MOVE, mas o `source_id`
    # é o REATOR → a regra "dono do source" barraria o mover. Para esse kind,
    # autorizamos o DM OU o dono do PC do TURNO ATUAL (o mover). Conservador: só
    # para `opportunity_attack`; `contest` segue inalterado.
    def authorized_to_initiate?(payload)
      return true if site_or_table_dm?

      case payload['kind']
      when ::Combat::InteractionService::KIND_OPPORTUNITY_ATTACK
        current_turn_belongs_to_user?
      when ::Combat::InteractionService::KIND_HOSTILE_CASTING
        # NPC continua exclusivo do Mestre. Um PC no próprio turno pode abrir a
        # janela automaticamente pela hotbar antes de confirmar a magia.
        authorized_hostile_casting_source?(payload['source_id'])
      when ::Combat::InteractionService::KIND_INSTINCTIVE_FORTITUDE
        # O DISPARO vem de QUEM APLICOU o dano (o atacante do turno atual, ou o
        # Mestre por NPC — já coberto por site_or_table_dm). O `source_id` é o
        # Bárbaro CAÍDO (reator), não o atacante; então "dono do source" barraria
        # o atacante. Autorizamos o dono do PC do turno atual, mirror do OA.
        current_turn_belongs_to_user? || owns_character?(payload['source_id'])
      when ::Combat::InteractionService::KIND_PROTECTIVE_SWAP
        # O DISPARO vem do ATACANTE (dono do turno; NPC → Mestre já coberto). O
        # `source_id` é o Protetor (reator), não o atacante → "dono do source"
        # barraria o atacante. Autorizamos o dono do PC do turno atual, mirror do OA.
        current_turn_belongs_to_user?
      when ::Combat::InteractionService::KIND_TRIBE_DEFENDER
        # O DISPARO vem de QUEM APLICOU o dano (atacante do turno, ou Mestre por
        # NPC). O `source_id` é o Defensor (reator). Mirror da Fortitude Instintiva.
        current_turn_belongs_to_user? || owns_character?(payload['source_id'])
      when ::Combat::InteractionService::KIND_COMBAT_INSPIRATION_AC
        # O DISPARO vem do ATACANTE (dono do turno; NPC → Mestre já coberto). O
        # `source_id` é o ALVO (reator) → "dono do source" barraria o atacante.
        # Mirror do OA. O `|| owns_character?` cobre o alvo reabrindo a própria
        # janela após um reload.
        current_turn_belongs_to_user? || owns_character?(payload['source_id'])
      else
        owns_character?(payload['source_id'])
      end
    end

    def authorized_hostile_casting_source?(source_id)
      return true if site_or_table_dm?
      return false unless current_turn_belongs_to_user?

      current = current_turn_combatant
      return false unless current

      raw = source_id.to_s
      if raw.start_with?('pc-', 'npc-')
        source = resolve_combatant_by_identity(raw)
        source.present? && current.id == source.id
      else
        [current.id.to_s, current.combatable_id.to_s].include?(raw)
      end
    end

    def authorized_to_clear?
      return true if site_or_table_dm?
      current = @combat_state&.active_interaction
      return false if current.blank?
      # Fúria Protetora: quem LIMPA (após executar o swap+retarget) é o ATACANTE,
      # dono do turno — não o Protetor (`source_id`). Mirror da exceção do initiate.
      return current_turn_belongs_to_user? if current['kind'] == ::Combat::InteractionService::KIND_PROTECTIVE_SWAP
      # Defensor da Tribo: quem LIMPA (após mover+proteger) é o aplicador do dano,
      # dono do turno. Mirror.
      return current_turn_belongs_to_user? if current['kind'] == ::Combat::InteractionService::KIND_TRIBE_DEFENDER
      # Inspiração em Combate: CA — quem LIMPA (após ler a CA efetiva e decidir o
      # V/X) é o ATACANTE, dono do turno. Mirror.
      if current['kind'] == ::Combat::InteractionService::KIND_COMBAT_INSPIRATION_AC
        return current_turn_belongs_to_user? || owns_character?(current['source_id'])
      end
      if current['kind'] == ::Combat::InteractionService::KIND_HOSTILE_CASTING
        return current_turn_belongs_to_user? || owns_character?(current.dig('hostile_casting', 'caster_id'))
      end
      owns_character?(current['source_id'])
    end

    # Quem pode responder: DM (resolve NPCs/`owned_by_dm`) OU dono do PC
    # `character_id` que está em `pending_responders`.
    #
    # ⚠️ `owned_by_dm` NÃO é gate de autz — é dica de roteamento congelada no EMIT, e o
    # emissor (ex.: o MOVER que dispara o OA) NÃO conhece o dono exato do reator, só que
    # é um PC não-temp; às vezes carimba `owned_by_dm:true` num PC de JOGADOR (bug: o
    # reator não conseguia ignorar/atacar o próprio AO → a interação ficava presa e
    # travava a hotbar do mover). `owns_character?` é a VERDADE: só o dono do Character
    # passa; NPC (sem Character) e PC de outro jogador caem fora sozinhos. O roteamento do
    # PROMPT já manda o dm-temp-npc ao DM (front `interactionResponderVisible` exclui
    # dmTempNpcCharacterIds), então o dono de um dm-temp-npc não dispara respond aqui.
    def authorized_to_respond?(current, rp)
      return true if site_or_table_dm?

      character_id = rp['character_id'].to_s
      responder = Array(current['pending_responders']).find { |r| r['character_id'].to_s == character_id }
      return false if responder.nil?

      owns_character?(character_id)
    end

    # `source_id`/`character_id` são characterIds (string). Confirma que o
    # Character pertence ao usuário corrente.
    def owns_character?(character_id)
      return false if character_id.to_s.empty?

      char = Character.find_by(id: character_id)
      char&.user_id == @current_user.id
    end

    def forbidden!
      render json: { error: 'sem permissão para esta interação de combate' }, status: :forbidden
    end

    # --- Ataque de Oportunidade (respond server-side) --------------------------

    # Ramo OA do respond (F0 — base loop-free). Server-side fecha DOIS gaps:
    #   1) auth: o REATOR age FORA do próprio turno, então o DANO é aplicado AQUI
    #      (não confiamos no cliente p/ mutar o HP do mover).
    #   2) loop: ao resolver, a interação é LIMPA SERVER-SIDE
    #      (`active_interaction` → nil) — antes ela ficava em `phase:'resolved'`
    #      e dependia de ALGUM cliente disparar o DELETE; quando o cliente certo
    #      não estava presente, travava/loopava. Agora o feed também sai do
    #      backend (`log_oa_resolved`), não do efeito de resolução do front.
    #
    # `with_lock` (SELECT FOR UPDATE) serializa contra corrida (dois responds /
    # respond vs clear). Idempotente: se a interação já foi limpa (nil) ou o
    # responder já respondeu, devolve o estado corrente sem reaplicar dano.
    #
    # `ignored:true` = o reator abriu mão da reação → NÃO consome reação, NÃO
    # aplica dano; apenas limpa a interação e loga a desistência.
    # Consome a reação do combatente respeitando a houserule "1 reação por
    # RODADA": marca `actions_used.reaction=true` E grava `reactionUsedRound`
    # (a rodada do uso) — um marcador SERVER-OWNED (o front NUNCA o envia). Isso
    # mantém a reação GASTA até o FIM da rodada, inclusive no turno do reator.
    # As outras duas pontas respeitam o marcador: `apply_reaction_round_lock!`
    # (combat_combatants#update — blinda contra o reset defensivo do front) e
    # `reset_turn_actions!` (model — a mesma regra na virada server-side).
    # `extra_turn_state` funde chaves adicionais no MESMO update, atômico com o
    # consumo (ex.: `guardingAlly` do Defensor, estado de Fúria da Fortitude).
    # `drop_turn_state_keys` remove chaves no MESMO update (ex.: gastar o dado da
    # Inspiração Bárdica junto com a reação). Merge não apaga — sem isto, o dado
    # sobreviveria e poderia ser gasto de novo por uma segunda janela.
    def consume_reaction!(cc, extra_turn_state = {}, drop_turn_state_keys: [])
      au = Hash(cc.actions_used).merge('reaction' => true)
      ts = Hash(cc.turn_state).merge(extra_turn_state).merge('reactionUsedRound' => @combat_state.round.to_i)
      ts = ts.except(*Array(drop_turn_state_keys))
      cc.update!(actions_used: au, turn_state: ts)
    end

    def respond_opportunity_attack(current)
      phase = current['phase'].to_s
      oa_response = respond_params['opportunity_attack'] || {}
      return prepare_opportunity_attack(current) if phase == 'roll' && truthy(oa_response['commit'])
      if %w[awaiting_protector awaiting_consent].include?(phase)
        return respond_opportunity_attack_protective_swap(current)
      end
      if phase == 'awaiting_swap_apply'
        return complete_opportunity_attack_swap(current) if truthy(oa_response['swap_applied'])

        return render(
          json: { error: respond_error_message(:invalid_response) },
          status: respond_error_status(:invalid_response),
        )
      end

      mover_cc = nil
      reactor_cc = nil
      log_data = nil
      damage_applied = false
      reaction_consumed = false

      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction

        # Idempotência: a interação já foi resolvida/limpa (nil/resolved) ou o
        # responder já respondeu → não reaplica dano nem reação.
        if current.blank? || current['phase'] == 'resolved' || oa_responder_already_responded?(current)
          return render json: { active_interaction: @combat_state.active_interaction }, status: :ok
        end

        ignore = ActiveModel::Type::Boolean.new.cast(respond_params.dig('opportunity_attack', 'ignored'))
        # ACERTO/ERRO é DECISÃO DO MESTRE (V/X no chat), não mais comparação vs CA.
        # `hit:true` acertou; `hit:false` errou. Compat. legado: quando `hit`
        # ausente, cai no comportamento antigo (roll >= CA do mover).
        hit_param = respond_params.dig('opportunity_attack', 'hit')

        next_payload, err = ::Combat::InteractionService.apply_response(current, respond_params)
        if err
          return render(json: { error: respond_error_message(err) }, status: respond_error_status(err))
        end

        oa = next_payload['opportunity_attack'] || {}
        mover_cc = resolve_mover_combatant(next_payload)
        # O mover só é OBRIGATÓRIO quando há DANO a aplicar (ver ramo abaixo). No
        # IGNORAR/ERRO o reator não toca o HP do mover, então um mover não-resolvido
        # NÃO pode travar a reação — era o BUG: ignorar o 1.º AO dava 422 "mover
        # combatant não encontrado", a interação não limpava e o 2.º AO não abria.
        # Dado do mover ausente vira nil-safe aqui; a exigência fica no ramo de dano.
        mover_ac   = mover_cc&.ac.to_i
        roll_total = oa.dig('roll', 'total').to_i
        damage     = oa['damage'].to_i
        outcome =
          if hit_param.nil?
            roll_total >= mover_ac ? 'hit' : 'miss'   # legado (sem decisão do Mestre)
          else
            ActiveModel::Type::Boolean.new.cast(hit_param) ? 'hit' : 'miss'
          end

        reactor_cc = resolve_reactor_combatant(next_payload)

        # Dano: só quando NÃO ignorou, o Mestre confirmou ACERTO e há dano > 0.
        # O `damage` do OA é BRUTO (o reator rola sem conhecer as defesas do
        # mover), então mitigar aqui é correto — não há dupla mitigação. Se o
        # cliente enviar `damage_type`/`magical`, o mover ganha resistência/
        # imunidade/HAM; ausentes → dano cheio (compat retroativa).
        if !ignore && outcome == 'hit' && damage.positive?
          # Aqui SIM o mover é necessário (aplicar dano no HP). Sem ele, 422.
          return render(json: { error: 'mover combatant não encontrado' }, status: :unprocessable_entity) if mover_cc.nil?
          typing = oa_damage_typing(oa, respond_params['opportunity_attack'])
          result = ::Combat::DamageService.call(
            combatant: mover_cc,
            amount: damage,
            current_user: @current_user,
            damage_type: typing[:damage_type],
            magical: typing[:magical],
          )
          if result.success?
            mover_cc = result.result[:combatant]
            damage_applied = true
          end
        end

        # Reação consumida pelo REATOR só quando NÃO ignorou (ignorar = não
        # reagiu → não gasta reação). Server-side, persiste.
        if !ignore && reactor_cc
          consume_reaction!(reactor_cc)
          reaction_consumed = true
        end

        # Dados p/ o log server-side (capturados antes de sair do lock).
        log_data = {
          mover_name:    mover_cc&.name.to_s.presence || oa['mover_name'].to_s,
          reactor_name:  reactor_cc&.name.to_s.presence || oa['reactor_name'].to_s,
          roll_total:    roll_total,
          mover_ac:      mover_ac,
          damage:        damage,
          outcome:       outcome,
          ignore:        ignore,
        }

        # F0 — LIMPA server-side (active_interaction → nil) em vez de persistir
        # `phase:'resolved'`. Idempotente via `clear_active_interaction!`.
        @combat_state.clear_active_interaction!
      end

      @combat_state.reload
      # Ordem: combatant_upserted (mover, se dano) → state_changed (já com
      # active_interaction=nil) → log_appended (feed server-side).
      ::Combat::Broadcaster.combatant_upserted(mover_cc, **realtime_broadcast_context) if mover_cc && damage_applied
      ::Combat::Broadcaster.combatant_upserted(reactor_cc, **realtime_broadcast_context) if reactor_cc && reaction_consumed
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      log_oa_resolved(@schedule, log_data) if log_data
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # O clique "Atacar" compromete o AO. Se o front enviou uma Fúria Protetora
    # elegível, ela vira subfase do mesmo active_interaction; caso contrário o AO
    # segue direto para a rolagem.
    def prepare_opportunity_attack(_current)
      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        unless current&.dig('kind') == ::Combat::InteractionService::KIND_OPPORTUNITY_ATTACK && current['phase'] == 'roll'
          return render json: { active_interaction: current }, status: :ok
        end

        next_payload, err = ::Combat::InteractionService.prepare_opportunity_attack(current, respond_params)
        if err
          return render(json: { error: respond_error_message(err) }, status: respond_error_status(err))
        end
        @combat_state.set_active_interaction!(next_payload)
      end

      @combat_state.reload
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # Decide as fases Protetor → consentimento do aliado dentro do próprio AO.
    # A reação do Protetor é consumida somente quando o aliado consente.
    def respond_opportunity_attack_protective_swap(_current)
      protector_cc = nil
      reaction_consumed = false

      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        unless current&.dig('kind') == ::Combat::InteractionService::KIND_OPPORTUNITY_ATTACK &&
               %w[awaiting_protector awaiting_consent].include?(current['phase'])
          return render json: { active_interaction: current }, status: :ok
        end

        previous_phase = current['phase']
        next_payload, err = ::Combat::InteractionService.apply_opportunity_attack_protective_swap_response(
          current,
          respond_params,
        )
        if err
          return render(json: { error: respond_error_message(err) }, status: respond_error_status(err))
        end

        if previous_phase == 'awaiting_consent' && next_payload['phase'] == 'awaiting_swap_apply'
          protector_id = next_payload.dig('protective_swap', 'reactor_char_id')
          protector_cc = resolve_combatant_by_identity(protector_id)
          consume_reaction!(protector_cc) if protector_cc
          reaction_consumed = protector_cc.present?
        end

        @combat_state.set_active_interaction!(next_payload)
      end

      @combat_state.reload
      ::Combat::Broadcaster.combatant_upserted(protector_cc, **realtime_broadcast_context) if reaction_consumed
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # O controlador do aliado confirma que a troca já foi persistida no mapa.
    # Retargeta o mesmo AO para o Protetor e libera a rolagem do reator.
    def complete_opportunity_attack_swap(_current)
      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        unless current&.dig('kind') == ::Combat::InteractionService::KIND_OPPORTUNITY_ATTACK &&
               current['phase'] == 'awaiting_swap_apply'
          return render json: { active_interaction: current }, status: :ok
        end

        swap = current['protective_swap'] || {}
        protector_cc = resolve_combatant_by_identity(swap['reactor_char_id'])
        if protector_cc.nil?
          return render(json: { error: 'combatente Protetor não encontrado' }, status: :unprocessable_entity)
        end

        next_payload, err = ::Combat::InteractionService.complete_opportunity_attack_swap(
          current,
          respond_params,
          mover_identity: swap['reactor_char_id'],
          mover_combatant_id: protector_cc.id,
          mover_token_id: swap['reactor_token_id'],
          mover_name: protector_cc.name,
        )
        if err
          return render(json: { error: respond_error_message(err) }, status: respond_error_status(err))
        end
        @combat_state.set_active_interaction!(next_payload)
      end

      @combat_state.reload
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # Cria a linha do feed (SessionLog kind combat) do OA resolvido e a propaga
    # via `Broadcaster.log_appended`. O feed sai do BACKEND (o front NÃO deve
    # logar no efeito de resolução). Defensivo: no-op sem schedule/dados.
    def log_oa_resolved(schedule, data)
      return if schedule.blank? || data.blank?

      mover   = data[:mover_name].to_s.presence || 'Alvo'
      reactor = data[:reactor_name].to_s.presence || 'Reator'

      # O Mestre decide V/X no chat — o texto não cita a CA (a decisão é do
      # Mestre, não da comparação roll vs CA).
      message =
        if data[:ignore]
          "🛡️ #{reactor} abriu mão da reação contra #{mover}."
        elsif data[:outcome] == 'hit'
          "⚔️ #{reactor} reagiu ao movimento de #{mover}: ACERTOU — #{data[:damage]} de dano."
        else
          "⚔️ #{reactor} reagiu ao movimento de #{mover}: ERROU."
        end

      log = schedule.session_logs.new(kind: :combat, actor: reactor, message: message)
      return unless log.save

      ::Combat::Broadcaster.log_appended(log, **realtime_broadcast_context)
    end

    # --- Consentimento de Alvo (respond server-side, fase única) ---------------
    #
    # O DONO do PC alvo (`character_id` pendente) decide: `refuse` → a magia não o
    # afeta; `accept` → prossegue. Nenhum recurso é consumido pelo conjurador na
    # recusa/cancelamento (F3.6) — a interação em si é livre. Limpa server-side +
    # loga. Aversão à Magia (Desistente) auto-recusa: o front pré-seleciona recusar.
    def respond_target_consent(current)
      log_data = nil

      rp = respond_params
      tc_resp = rp['target_consent'].is_a?(Hash) ? rp['target_consent'] : {}
      refuse = ActiveModel::Type::Boolean.new.cast(tc_resp['refuse'])
      accept = ActiveModel::Type::Boolean.new.cast(tc_resp['accept'])
      character_id = rp['character_id'].to_s

      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        if current.blank? || current['kind'] != ::Combat::InteractionService::KIND_TARGET_CONSENT
          return render json: { active_interaction: @combat_state.active_interaction }, status: :ok
        end

        responder = Array(current['pending_responders']).find do |r|
          r['character_id'].to_s == character_id && ![true, 1, '1', 'true'].include?(r['responded'])
        end
        return render(json: { active_interaction: current }, status: :ok) if responder.nil?

        return render(json: { error: 'informe accept ou refuse' }, status: :unprocessable_entity) unless refuse || accept

        tc = current['target_consent'] || {}
        target_name = reactor_display_name(character_id, tc)
        log_data = { kind: refuse ? 'refuse' : 'accept', target_name: target_name, caster_name: tc['caster_name'], spell_name: tc['spell_name'] }
        @combat_state.clear_active_interaction!
      end

      @combat_state.reload
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      log_target_consent(@schedule, log_data) if log_data
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # Feed server-side do Consentimento de Alvo.
    def log_target_consent(schedule, data)
      return if schedule.blank? || data.blank?

      target = data[:target_name].to_s.presence || 'O alvo'
      caster = data[:caster_name].to_s.presence || 'o conjurador'
      spell  = data[:spell_name].to_s.presence

      message =
        if data[:kind] == 'refuse'
          "🚫 #{target} recusa #{spell ? "#{spell} de " : ''}#{caster} — a magia voluntária não o afeta."
        else
          "✅ #{target} aceita #{spell ? "#{spell} de " : ''}#{caster}."
        end

      log = schedule.session_logs.new(kind: :combat, actor: target, message: message)
      return unless log.save

      ::Combat::Broadcaster.log_appended(log, **realtime_broadcast_context)
    end

    # --- Fortitude Instintiva (respond server-side, fase única) ----------------
    #
    # O DONO do PC caído (`character_id` pendente) decide (M2/M3):
    #   `accept:true`  → entra em Fúria: HP=1, sai de Morrendo (heal! zera
    #                    is_dead/is_stabilized), reseta death_saves, grava o
    #                    turn_state de fúria (rageRoundsRemaining=10, mesma fonte
    #                    única do hotbar), CONSOME a reação (F14.4, server-side).
    #                    A Fúria Implacável é passiva enquanto em fúria (front).
    #   `decline:true` → NÃO consome nada; permanece Morrendo. Limpa e loga.
    #
    # O consumo de 1 USO de Fúria (recurso de classe) fica no tracker client-side
    # do jogador (o recurso não é server-authoritative) — o log lembra de marcar.
    # `with_lock` serializa contra corrida; idempotente se a interação já mudou.
    def respond_instinctive_fortitude(current)
      reactor_cc = nil
      log_data = nil

      rp = respond_params
      if_resp = rp['instinctive_fortitude'].is_a?(Hash) ? rp['instinctive_fortitude'] : {}
      accept  = ActiveModel::Type::Boolean.new.cast(if_resp['accept'])
      decline = ActiveModel::Type::Boolean.new.cast(if_resp['decline'])
      character_id = rp['character_id'].to_s

      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        if current.blank? || current['kind'] != ::Combat::InteractionService::KIND_INSTINCTIVE_FORTITUDE
          return render json: { active_interaction: @combat_state.active_interaction }, status: :ok
        end

        responder = Array(current['pending_responders']).find do |r|
          r['character_id'].to_s == character_id && ![true, 1, '1', 'true'].include?(r['responded'])
        end
        return render(json: { active_interaction: current }, status: :ok) if responder.nil?

        return render(json: { error: 'informe accept ou decline' }, status: :unprocessable_entity) unless accept || decline

        blk = current['instinctive_fortitude'] || {}
        reactor_cc = resolve_combatant_by_identity(character_id)
        reactor_name = reactor_cc&.name.to_s.presence || blk['downed_name'].to_s.presence || reactor_display_name(character_id, blk)

        if accept && reactor_cc
          # Entra em Fúria: HP=1 (heal! sai de Morrendo + zera is_dead/is_stabilized),
          # reseta death saves, grava o turn_state de fúria e consome a reação.
          reactor_cc.death_saves = CombatCombatant::RESET_DEATH_SAVES.dup
          reactor_cc.heal!(1) # persiste hp_current=1 + is_dead/is_stabilized=false + death_saves
          # ⚠️ Chaves EXPLÍCITAS: `consume_reaction!` tem keyword arg
          # (`drop_turn_state_keys`), então um hash sem chaves seria lido como
          # keywords e estouraria `unknown keyword: "rageRoundsRemaining"`.
          consume_reaction!(reactor_cc,
                            { 'rageRoundsRemaining' => 10,
                              'rageTookDamageSinceLastTurn' => false })
          log_data = { kind: 'accept', reactor_name: reactor_name }
        else
          # Recusa (ou aceitou sem combatant resolvido): não muta nada.
          log_data = { kind: 'decline', reactor_name: reactor_name }
        end

        @combat_state.clear_active_interaction!
      end

      @combat_state.reload
      # accept muta o combatant (HP/turn_state/reação) → broadcast antes do state.
      ::Combat::Broadcaster.combatant_upserted(reactor_cc, **realtime_broadcast_context) if reactor_cc && log_data && log_data[:kind] == 'accept'
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      log_instinctive_fortitude(@schedule, log_data) if log_data
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # --- Fúria Protetora: Trocar de Lugar (respond server-side) ----------------
    #
    # Fluxo de DUAS fases (dois respondedores sequenciais):
    #   `awaiting_protector` — o Protetor (`source_id`) `accept` (→ pede
    #     consentimento do aliado) ou `decline` (→ resolve 'declined').
    #   `awaiting_consent`   — o dono do aliado `accept` (→ consome a reação do
    #     Protetor server-side + resolve 'accepted') ou `decline` (→ 'declined').
    #
    # NÃO limpa a interação: resolve para `phase:'resolved'` + `outcome`. O front
    # do ATACANTE observa o `resolved`, executa o SWAP de posição (updateMap) e o
    # RETARGET do ataque, e então limpa (DELETE). `with_lock` serializa; qualquer
    # dupla-resposta é idempotente (sem responder pendente → devolve o estado).
    def respond_protective_swap(current)
      rp = respond_params
      ps_resp = rp['protective_swap'].is_a?(Hash) ? rp['protective_swap'] : {}
      accept  = ActiveModel::Type::Boolean.new.cast(ps_resp['accept'])
      decline = ActiveModel::Type::Boolean.new.cast(ps_resp['decline'])
      character_id = rp['character_id'].to_s
      reactor_cc = nil
      log_data = nil

      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        if current.blank? || current['kind'] != ::Combat::InteractionService::KIND_PROTECTIVE_SWAP
          return render json: { active_interaction: @combat_state.active_interaction }, status: :ok
        end

        responder = Array(current['pending_responders']).find do |r|
          r['character_id'].to_s == character_id && ![true, 1, '1', 'true'].include?(r['responded'])
        end
        return render(json: { active_interaction: current }, status: :ok) if responder.nil?
        return render(json: { error: 'informe accept ou decline' }, status: :unprocessable_entity) unless accept || decline

        blk   = current['protective_swap'] || {}
        phase = current['phase'].to_s

        if decline
          # Recusa em qualquer fase encerra sem swap nem consumo de reação.
          resolved = current.merge(
            'phase' => 'resolved',
            'pending_responders' => [],
            'protective_swap' => blk.merge('outcome' => 'declined'),
          )
          @combat_state.set_active_interaction!(resolved)
          log_data = { kind: 'declined', by: (phase == 'awaiting_protector' ? 'protector' : 'ally') }
        elsif phase == 'awaiting_protector'
          # Protetor aceitou → pede consentimento do dono do aliado (fase 2).
          ally_id = blk['ally_char_id'].to_s
          nxt = current.merge(
            'phase' => 'awaiting_consent',
            'pending_responders' => [
              {
                'character_id' => ally_id,
                'need' => 'consent',
                'owned_by_dm' => truthy(blk['ally_owned_by_dm']),
                'responded' => false,
              },
            ],
          )
          @combat_state.set_active_interaction!(nxt)
          log_data = { kind: 'protector_accepted' }
        else
          # Aliado consentiu → consome a reação do Protetor (server-authoritative)
          # e resolve 'accepted'. O SWAP + retarget são executados pelo front.
          reactor_id = blk['reactor_char_id'].to_s
          reactor_cc = resolve_combatant_by_identity(reactor_id)
          consume_reaction!(reactor_cc) if reactor_cc
          resolved = current.merge(
            'phase' => 'resolved',
            'pending_responders' => [],
            'protective_swap' => blk.merge('outcome' => 'accepted'),
          )
          @combat_state.set_active_interaction!(resolved)
          log_data = { kind: 'accepted' }
        end
      end

      @combat_state.reload
      # accept (fase 2) consome a reação do Protetor → broadcast do combatant antes do state.
      ::Combat::Broadcaster.combatant_upserted(reactor_cc, **realtime_broadcast_context) if reactor_cc && log_data && log_data[:kind] == 'accepted'
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # --- Defensor da Tribo: respond server-side (fase única) -------------------
    #
    # O Defensor `accept` (consome a reação + `outcome:accepted`; o front move o
    # Defensor até o espaço do aliado e marca o aliado não-alvejável) ou `decline`
    # (`outcome:declined`, sem consumo). NÃO limpa: resolve para `phase:'resolved'`;
    # o front do disparador observa e executa/limpa. `with_lock` + idempotente.
    def respond_tribe_defender(current)
      rp = respond_params
      td_resp = rp['tribe_defender'].is_a?(Hash) ? rp['tribe_defender'] : {}
      accept  = ActiveModel::Type::Boolean.new.cast(td_resp['accept'])
      decline = ActiveModel::Type::Boolean.new.cast(td_resp['decline'])
      character_id = rp['character_id'].to_s
      defender_cc = nil
      log_data = nil

      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        if current.blank? || current['kind'] != ::Combat::InteractionService::KIND_TRIBE_DEFENDER
          return render json: { active_interaction: @combat_state.active_interaction }, status: :ok
        end

        responder = Array(current['pending_responders']).find do |r|
          r['character_id'].to_s == character_id && ![true, 1, '1', 'true'].include?(r['responded'])
        end
        return render(json: { active_interaction: current }, status: :ok) if responder.nil?
        return render(json: { error: 'informe accept ou decline' }, status: :unprocessable_entity) unless accept || decline

        blk = current['tribe_defender'] || {}
        if accept
          defender_cc = resolve_combatant_by_identity(blk['defender_char_id'].to_s)
          if defender_cc
            # ATÔMICO: consome a reação (com o marcador da houserule por-rodada)
            # E marca quem o Defensor guarda — o front NÃO deve repatchar
            # actions_used depois (sobrescreveria o consumo).
            # Chaves explícitas — ver a nota em respond_instinctive_fortitude.
            consume_reaction!(defender_cc, { 'guardingAlly' => blk['ally_token_id'].to_s })
          end
          resolved = current.merge('phase' => 'resolved', 'pending_responders' => [],
                                   'tribe_defender' => blk.merge('outcome' => 'accepted'))
          @combat_state.set_active_interaction!(resolved)
          log_data = { kind: 'accepted' }
        else
          resolved = current.merge('phase' => 'resolved', 'pending_responders' => [],
                                   'tribe_defender' => blk.merge('outcome' => 'declined'))
          @combat_state.set_active_interaction!(resolved)
          log_data = { kind: 'declined' }
        end
      end

      @combat_state.reload
      ::Combat::Broadcaster.combatant_upserted(defender_cc, **realtime_broadcast_context) if defender_cc && log_data && log_data[:kind] == 'accepted'
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # --- Inspiração em Combate: CA (respond server-side, fase única) -----------
    #
    # O ALVO do ataque (`character_id` pendente) decide (M2/M3):
    #   `accept:true`  → soma o `die_roll` à CA CONTRA ESTE ATAQUE: consome a
    #                    reação E o dado (atômico, no mesmo update) e resolve com
    #                    `final_ac`. O V/X continua sendo do MESTRE, agora contra
    #                    a CA nova.
    #   `decline:true` → `outcome:'declined'`; NADA é consumido (F3.18) — nem a
    #                    reação, nem o dado.
    #
    # NÃO limpa a interação: resolve para `phase:'resolved'`. O front do ATACANTE
    # (ou o Mestre) lê o desfecho, repõe a CA no card e então limpa (DELETE).
    # `with_lock` serializa; idempotente se a interação já mudou.
    def respond_combat_inspiration_ac(current)
      rp = respond_params
      ci_resp = rp['combat_inspiration_ac'].is_a?(Hash) ? rp['combat_inspiration_ac'] : {}
      accept  = ActiveModel::Type::Boolean.new.cast(ci_resp['accept'])
      decline = ActiveModel::Type::Boolean.new.cast(ci_resp['decline'])
      die_roll = ci_resp['die_roll']
      character_id = rp['character_id'].to_s
      reactor_cc = nil
      log_data = nil

      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        if current.blank? || current['kind'] != ::Combat::InteractionService::KIND_COMBAT_INSPIRATION_AC
          return render json: { active_interaction: @combat_state.active_interaction }, status: :ok
        end

        responder = Array(current['pending_responders']).find do |r|
          r['character_id'].to_s == character_id && ![true, 1, '1', 'true'].include?(r['responded'])
        end
        return render(json: { active_interaction: current }, status: :ok) if responder.nil?
        return render(json: { error: 'informe accept ou decline' }, status: :unprocessable_entity) unless accept || decline

        blk = current['combat_inspiration_ac'] || {}

        if accept
          # O dado é rolado no cliente que decide (mesmo desenho do OA), mas o
          # SERVIDOR valida a faixa: um `die_roll` fora dela viraria CA inventada.
          sides = blk['die'].to_s.delete_prefix('d').to_i
          roll = die_roll.to_i
          unless die_roll.to_s.match?(/\A\d+\z/) && roll.between?(1, sides)
            return render(json: { error: "die_roll inválido para #{blk['die']}" }, status: :unprocessable_entity)
          end

          reactor_cc = resolve_combatant_by_identity(character_id)
          if reactor_cc
            # ATÔMICO: a reação (com o marcador da houserule por-rodada) E o dado
            # gasto saem no MESMO update. Separar abriria a janela para o dado ser
            # reusado por uma segunda oferta antes do primeiro PATCH chegar.
            # `pendingBardicInspiration` cai junto: sem o dado, uma decisão aberta
            # sobre outra rolagem ficaria órfã travando a hotbar do portador.
            consume_reaction!(
              reactor_cc, {},
              drop_turn_state_keys: %w[bardicInspiration pendingBardicInspiration],
            )
          end

          resolved = current.merge(
            'phase' => 'resolved',
            'pending_responders' => [],
            'combat_inspiration_ac' => blk.merge(
              'outcome' => 'accepted',
              'die_roll' => roll,
              'final_ac' => blk['base_ac'].to_i + roll,
            ),
          )
          @combat_state.set_active_interaction!(resolved)
          log_data = {
            kind: 'accepted',
            target_name: reactor_cc&.name.to_s.presence || blk['target_name'].to_s,
            attacker_name: blk['attacker_name'].to_s,
            die: blk['die'].to_s,
            die_roll: roll,
            base_ac: blk['base_ac'].to_i,
            final_ac: blk['base_ac'].to_i + roll,
          }
        else
          resolved = current.merge(
            'phase' => 'resolved',
            'pending_responders' => [],
            'combat_inspiration_ac' => blk.merge('outcome' => 'declined'),
          )
          @combat_state.set_active_interaction!(resolved)
          log_data = { kind: 'declined', target_name: blk['target_name'].to_s }
        end
      end

      @combat_state.reload
      ::Combat::Broadcaster.combatant_upserted(reactor_cc, **realtime_broadcast_context) if reactor_cc && log_data && log_data[:kind] == 'accepted'
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      log_combat_inspiration_ac(@schedule, log_data) if log_data
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # PERSONALIDADE FORTE — aceitar gasta a REAÇÃO do Bardo e grava `demoralized`
    # no AGRESSOR; recusar não consome nada.
    #
    # ⚠️ A fonte vai em `turn_state['conditionSourceByActor']`, NÃO dentro da
    # linha da condição. O leitor do front (`readConditionSourceMap`) só aceita
    # `{ actorKey: String, round: Number }` naquela chave, e é de lá que sai o par
    # vantagem/desvantagem. Gravar a fonte na condição faria o badge aparecer e o
    # par nunca disparar — tudo "parece" funcionar, que é o pior modo de falhar.
    #
    # `appliedTurnKey` guarda a INSTÂNCIA de turno da aplicação. Como reação, a
    # marca nasce dentro do turno do agressor; sem isso o sweeper do front a
    # apagaria no fim desse mesmo turno e ele nunca atacaria com desvantagem.
    def respond_strong_personality(current)
      rp = respond_params
      sp_resp = rp['strong_personality'].is_a?(Hash) ? rp['strong_personality'] : {}
      accept  = ActiveModel::Type::Boolean.new.cast(sp_resp['accept'])
      decline = ActiveModel::Type::Boolean.new.cast(sp_resp['decline'])
      character_id = rp['character_id'].to_s
      bard_cc = nil
      aggressor_cc = nil
      log_data = nil

      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        if current.blank? || current['kind'] != ::Combat::InteractionService::KIND_STRONG_PERSONALITY
          return render json: { active_interaction: @combat_state.active_interaction }, status: :ok
        end

        responder = Array(current['pending_responders']).find do |r|
          r['character_id'].to_s == character_id && ![true, 1, '1', 'true'].include?(r['responded'])
        end
        return render(json: { active_interaction: current }, status: :ok) if responder.nil?
        return render(json: { error: 'informe accept ou decline' }, status: :unprocessable_entity) unless accept || decline

        blk = current['strong_personality'] || {}

        if accept
          bard_cc = resolve_combatant_by_identity(character_id)
          # RESOLVEDOR TOLERANTE, não `find_by(id:)`. O front grava aqui o id de
          # combatente DELE (`pc-<characterId>`), que não é a PK desta tabela.
          aggressor_cc = resolve_combatant_by_identity(blk['aggressor_combatant_id'])
          if aggressor_cc.nil?
            return render(json: { error: 'agressor não está mais no combate' }, status: :unprocessable_entity)
          end

          consume_reaction!(bard_cc, {}) if bard_cc

          conds = Array(aggressor_cc.conditions)
          unless conds.any? { |c| c.is_a?(Hash) && c['id'].to_s == 'demoralized' }
            conds += [{ 'id' => 'demoralized' }]
          end
          ts = Hash(aggressor_cc.turn_state)
          sources = Hash(ts['conditionSourceByActor'])
          # `actorKey` no espaço que o FRONT lê (personagem / `npc-<id>`), NUNCA
          # `bard_cc.id`: a PK de `combat_combatants` não existe para o front, e a
          # regra pareada (vantagem do Bardo × desvantagem do agressor) sai desta
          # comparação — chave errada = feature cosmética.
          # `round` é a âncora da expiração ("até o fim do PRÓXIMO turno dele"):
          # nasce na rodada N durante o turno do agressor e só cai quando o turno
          # dele terminar numa rodada maior.
          sources['demoralized'] = {
            'actorKey' => combatant_identity_key(bard_cc),
            'round' => @combat_state.round.to_i,
            'label' => blk['effect_label'].to_s.presence || 'Personalidade Forte',
          }
          aggressor_cc.update(conditions: conds, turn_state: ts.merge('conditionSourceByActor' => sources))

          # LIMPA em vez de deixar `resolved` pendurada. O efeito (condição no
          # agressor + reação consumida) já foi aplicado NESTE lock e ninguém
          # consome o `outcome` desta janela — mantê-la ocupava o slot ÚNICO de
          # `active_interaction` para sempre, e slot ocupado bloqueia toda janela
          # nova (foi o que impediu o Acorde Distrativo de abrir, 19/08).
          @combat_state.clear_active_interaction!
          log_data = {
            kind: 'accepted',
            bard_name: bard_cc&.name.to_s.presence || blk['bard_name'].to_s,
            aggressor_name: aggressor_cc.name.to_s.presence || blk['aggressor_name'].to_s,
          }
        else
          # Recusar não deixa efeito nenhum — some a janela junto (mesma razão
          # do ramo de cima: `resolved` sem consumidor é slot ocupado à toa).
          @combat_state.clear_active_interaction!
          log_data = { kind: 'declined', bard_name: blk['bard_name'].to_s, aggressor_name: blk['aggressor_name'].to_s }
        end
      end

      @combat_state.reload
      if log_data && log_data[:kind] == 'accepted'
        ::Combat::Broadcaster.combatant_upserted(bard_cc, **realtime_broadcast_context) if bard_cc
        ::Combat::Broadcaster.combatant_upserted(aggressor_cc, **realtime_broadcast_context) if aggressor_cc
      end
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      log_strong_personality(@schedule, log_data) if log_data
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    def log_strong_personality(schedule, data)
      return if schedule.blank? || data.blank?

      bard = data[:bard_name].to_s.presence || 'O Bardo'
      foe  = data[:aggressor_name].to_s.presence || 'o agressor'
      message =
        if data[:kind] == 'accepted'
          "😤 Personalidade Forte: #{bard} usa a reação e DESMORALIZA #{foe} — ele ataca #{bard} com desvantagem, e #{bard} o ataca com vantagem, até o fim do próximo turno dele."
        else
          "😤 #{bard} encara #{foe} e deixa passar — a reação não foi gasta."
        end

      log = schedule.session_logs.new(kind: :combat, actor: bard, message: message)
      log.save
    end

    # Feed server-side da Inspiração em Combate: CA. O log CITA a CA nova porque é
    # ela que o Mestre usa para decidir o V/X.
    def log_combat_inspiration_ac(schedule, data)
      return if schedule.blank? || data.blank?

      target = data[:target_name].to_s.presence || 'O alvo'
      message =
        if data[:kind] == 'accepted'
          attacker = data[:attacker_name].to_s.presence || 'o atacante'
          "🎵 Inspiração em Combate: #{target} usa a reação e soma 1#{data[:die]} → #{data[:die_roll]} à CA contra o ataque de #{attacker} (CA #{data[:base_ac]} → #{data[:final_ac]} só para este ataque)."
        else
          "🎵 #{target} guarda a Inspiração Bárdica — a CA contra este ataque não muda."
        end

      log = schedule.session_logs.new(kind: :combat, actor: target, message: message)
      return unless log.save

      ::Combat::Broadcaster.log_appended(log, **realtime_broadcast_context)
    end

    def truthy(val)
      [true, 1, '1', 'true', 'yes'].include?(val)
    end

    # Feed server-side da Fortitude Instintiva (SessionLog kind combat).
    def log_instinctive_fortitude(schedule, data)
      return if schedule.blank? || data.blank?

      reactor = data[:reactor_name].to_s.presence || 'O Bárbaro'
      message =
        if data[:kind] == 'accept'
          "🛡️ Fortitude Instintiva: #{reactor} entra em Fúria, ativa a Fúria Implacável e volta a 1 PV. (Consome 1 uso de Fúria — marque no tracker.)"
        else
          "💀 #{reactor} recusa a Fortitude Instintiva e permanece Morrendo."
        end

      log = schedule.session_logs.new(kind: :combat, actor: reactor, message: message)
      return unless log.save

      ::Combat::Broadcaster.log_appended(log, **realtime_broadcast_context)
    end

    # --- Frustrar Conjuração (respond server-side, 2 fases) --------------------
    #
    # Fase `declared` — o REATOR (Desistente PC) decide:
    #   `ignored:true`   → abriu mão (F10.6): NÃO consome reação, limpa.
    #   `frustrate:true` → usa a reação (F10.2): consome a reação server-side e
    #                      avança p/ `phase:'roll'`, trocando o pending responder
    #                      pelo MESTRE (`need:'arbitrate'`) para o TR do conjurador.
    # Fase `roll` — o MESTRE arbitra o TR de Sabedoria do conjurador vs a CD:
    #   `saved:true`  → sucesso: a magia PROSSEGUE (F10.5); limpa.
    #   `saved:false` → falha: a magia FALHA e o espaço é gasto (F10.4); limpa.
    #
    # `with_lock` serializa contra corrida; idempotente se a interação já mudou.
    def respond_hostile_casting(current)
      reactor_cc = nil
      caster_touched = nil
      chord_runtime_touched = nil
      chord_sheet_touched = nil
      log_data = nil
      reaction_consumed = false

      rp = respond_params
      hc_resp = rp['hostile_casting'].is_a?(Hash) ? rp['hostile_casting'] : {}
      ignored   = ActiveModel::Type::Boolean.new.cast(hc_resp['ignored'])
      frustrate = ActiveModel::Type::Boolean.new.cast(hc_resp['frustrate'])
      character_id = rp['character_id'].to_s

      @combat_state.with_lock do
        @combat_state.reload
        current = @combat_state.active_interaction
        if current.blank? || current['kind'] != ::Combat::InteractionService::KIND_HOSTILE_CASTING
          return render json: { active_interaction: @combat_state.active_interaction }, status: :ok
        end

        responder = Array(current['pending_responders']).find do |r|
          r['character_id'].to_s == character_id && ![true, 1, '1', 'true'].include?(r['responded'])
        end
        # Idempotência: já resolvido / não é meu turno de responder.
        return render(json: { active_interaction: current }, status: :ok) if responder.nil?

        hc = (current['hostile_casting'] || {}).dup
        phase = current['phase'].to_s

        if phase == 'declared'
          if ignored
            log_data = { kind: 'ignored', reactor_name: reactor_display_name(character_id, hc), caster_name: hc['caster_name'] }
            # OFERTA SERIAL: a janela pode ter VÁRIOS reatores elegíveis (Desistentes
            # + Bardos). Quem abre mão passa a vez ao próximo, e a janela só termina
            # quando ninguém mais tem o que decidir. Com um responder único isto é
            # idêntico ao comportamento anterior (limpava direto).
            remaining = Array(current['pending_responders']).map do |r|
              r['character_id'].to_s == character_id ? r.merge('responded' => true) : r
            end
            if remaining.any? { |r| ![true, 1, '1', 'true'].include?(r['responded']) }
              @combat_state.set_active_interaction!(current.merge('pending_responders' => remaining))
            else
              # Ninguém interveio: a conjuração segue.
              finish_hostile_casting!(current, hc, outcome: 'proceeds')
            end
          elsif ActiveModel::Type::Boolean.new.cast(hc_resp['distracting_chord'])
            # ── ACORDE DISTRATIVO (Bardo Virtuosismo L6) ────────────────────────
            # Mesma janela, outra resolução: em vez de o Mestre arbitrar um TR no
            # olho, o Bardo gasta reação + 1 dado de Inspiração e o conjurador
            # ganha um TR de SAB PENALIZADO pelo dado, pelo pipe único de TR.
            reactor_meta = (hc['reactors'] || {})[character_id].to_h
            unless reactor_meta['family'].to_s == 'virtuoso'
              return render(json: { error: 'este reator não tem Acorde Distrativo' }, status: :unprocessable_entity)
            end

            reactor_cc = resolve_combatant_by_identity(character_id)
            profile_command = ::Combat::DistractingChordProfile.call(combatant: reactor_cc)
            unless profile_command.success?
              return render(
                json: { error: profile_command.errors.full_messages.to_sentence },
                status: :unprocessable_entity,
              )
            end
            profile = profile_command.result

            die_roll = hc_resp['die_roll'].to_i
            sides = profile[:die].delete_prefix('d').to_i
            # O cliente ROLA e o servidor VALIDA a faixa (mesmo contrato da janela
            # de CA da Inspiração em Combate): sem isto, um cliente adulterado
            # mandaria uma penalidade arbitrária no TR do conjurador.
            if sides <= 0 || die_roll < 1 || die_roll > sides
              return render(json: { error: 'dado de Inspiração fora da faixa' }, status: :unprocessable_entity)
            end

            caster_cc = resolve_combatant_by_identity(hc['caster_id'].presence || current['source_id'])
            if caster_cc.nil?
              return render(json: { error: 'conjurador não está mais no combate' }, status: :unprocessable_entity)
            end

            # Mesma regra da descoberta (`Combat::ReactionEconomy`): carimbo de
            # rodada PASSADA = reação recarregada, mesmo com a flag crua ainda
            # `true`. A versão anterior exigia as duas condições e devolvia 409 a
            # cada clique — a carta aparecia e o botão não fazia nada (21/08).
            unless Combat::ReactionEconomy.available?(reactor_cc, @combat_state.round)
              return render(json: { error: 'reação já utilizada nesta rodada' }, status: :conflict)
            end


            runtime = profile[:sheet].runtime!
            runtime.lock!
            used = Hash(runtime.class_resources_used)['bardic_inspiration'].to_i
            if used >= profile[:total]
              return render(json: { error: 'sem Inspiração Bárdica disponível' }, status: :conflict)
            end

            runtime.update!(
              class_resources_used: Hash(runtime.class_resources_used).merge('bardic_inspiration' => used + 1),
            )
            chord_runtime_touched = runtime
            chord_sheet_touched = profile[:sheet]
            consume_reaction!(reactor_cc)
            reaction_consumed = true

            # Sobrescreve os dados declarados com a ficha real antes de persistir
            # o TR e retransmitir a interação para os outros clientes.
            reactor_meta = reactor_meta.merge(
              'family' => 'virtuoso',
              'name' => reactor_cc.name.to_s,
              'dc' => profile[:dc],
              'die' => profile[:die],
            )
            hc['reactors'] = Hash(hc['reactors']).merge(character_id => reactor_meta)

            card_group_id = "hc-chord-#{current['id']}"
            # ⚠️ O TR é do CONJURADOR, e quem escreve é o SERVIDOR. O cliente do
            # Bardo não pode mutar o turn_state de outro combatente fora do próprio
            # turno (403) — foi por isso que a Personalidade Forte também escreve
            # server-side.
            ts = Hash(caster_cc.turn_state)
            caster_cc.update!(turn_state: ts.merge(
              'pendingTargetSave' => {
                'saveId' => 'distracting-chord',
                'ability' => 'wis',
                'dc' => profile[:dc],
                'saveBonus' => hc['caster_save_bonus'].to_i,
                # O dado NÃO soma na CD: subtrai do teste (F6.5).
                'savePenalty' => die_roll,
                'sourceActorKey' => combatant_identity_key(reactor_cc),
                'sourceActorName' => reactor_cc&.name.to_s.presence || reactor_meta['name'].to_s,
                'onFailCondition' => '',
                'effectLabel' => 'MAGIA FALHA',
                'sourceLabel' => 'Acorde Distrativo',
                'emoji' => '🎸',
                'appliedRound' => @combat_state.round.to_i,
                'mode' => 'apply-on-fail',
                # "perde a concentração" é literal na regra.
                'onFailBreakConcentration' => true,
                'cardRollGroupId' => card_group_id,
                # Âncora que faz o resolvedor do TR FECHAR esta janela.
                'hostileCasting' => {
                  'interactionId' => current['id'].to_s,
                  'responderId' => character_id,
                },
              },
            ))
            caster_touched = caster_cc

            hc['frustrated_by'] = character_id
            hc['frustrated_by_name'] = reactor_cc&.name.to_s.presence || reactor_meta['name'].to_s
            hc['method'] = 'distracting_chord'
            hc['die_roll'] = die_roll
            hc['save_card_roll_group_id'] = card_group_id
            # Fase `roll`: o card de TR segue o caminho normal, e a carta do
            # Mestre continua como escape para arbitrar por cima dele.
            @combat_state.set_active_interaction!(current.merge(
              'phase' => 'roll',
              'hostile_casting' => hc,
              'pending_responders' => [
                { 'character_id' => current['source_id'].to_s, 'need' => 'arbitrate', 'owned_by_dm' => true, 'responded' => false },
              ],
            ))
            log_data = {
              kind: 'chord_offer',
              reactor_name: hc['frustrated_by_name'],
              caster_name: hc['caster_name'],
              die_roll: die_roll,
              dc: reactor_meta['dc'],
            }
          elsif frustrate
            reactor_cc = resolve_combatant_by_identity(character_id)
            if reactor_cc
              consume_reaction!(reactor_cc)
              reaction_consumed = true
            end
            hc['frustrated_by'] = character_id
            hc['frustrated_by_name'] = reactor_cc&.name.to_s.presence || reactor_display_name(character_id, hc)
            next_state = current.merge(
              'phase' => 'roll',
              'hostile_casting' => hc,
              'pending_responders' => [
                { 'character_id' => current['source_id'].to_s, 'need' => 'arbitrate', 'owned_by_dm' => true, 'responded' => false },
              ],
            )
            @combat_state.set_active_interaction!(next_state)
            log_data = { kind: 'frustrate_offer', reactor_name: hc['frustrated_by_name'], caster_name: hc['caster_name'] }
          else
            return render(json: { error: 'resposta inválida: informe frustrate ou ignored' }, status: :unprocessable_entity)
          end
        elsif phase == 'roll'
          return render(json: { error: 'saved ausente' }, status: :unprocessable_entity) unless hc_resp.key?('saved')

          saved = ActiveModel::Type::Boolean.new.cast(hc_resp['saved'])
          hc['outcome'] = saved ? 'proceeds' : 'frustrated'
          log_data = {
            kind: saved ? 'proceeds' : 'frustrated',
            reactor_name: hc['frustrated_by_name'],
            caster_name: hc['caster_name'],
            spell_name: hc['spell_name'],
            spell_level: hc['spell_level'],
            method: hc['method'],
          }
          if hc['method'].to_s == 'distracting_chord'
            caster_cc = resolve_combatant_by_identity(hc['caster_id'].presence || current['source_id'])
            if caster_cc
              ts = Hash(caster_cc.turn_state)
              patch = {}
              # Limpa o TR pendente NOS DOIS desfechos: o Mestre pode arbitrar antes
              # do card ser rolado, e um pending órfão travaria a hotbar do
              # conjurador para sempre. Só o NOSSO pending — um TR de outra fonte
              # que tenha chegado no meio não é nosso para apagar.
              if ts.dig('pendingTargetSave', 'saveId').to_s == 'distracting-chord'
                patch[:turn_state] = ts.except('pendingTargetSave')
              end
              # Falha pela ARBITRAGEM: o pipe do TR não rodou, então a quebra de
              # concentração (que lá é a flag `onFailBreakConcentration`) sai daqui.
              patch.merge!(is_concentrating: false, concentration_spell: nil) unless saved
              if patch.present?
                caster_cc.update(patch)
                caster_touched = caster_cc
              end
            end
          end
          finish_hostile_casting!(current, hc, outcome: hc['outcome'])
        else
          return render(json: { active_interaction: current }, status: :ok)
        end
      end

      @combat_state.reload
      ::Combat::Broadcaster.combatant_upserted(reactor_cc, **realtime_broadcast_context) if reactor_cc && reaction_consumed
      # O CONJURADOR também mudou (TR pendente escrito/limpo, concentração
      # derrubada) — sem este eco o card do TR não aparece para a mesa.
      ::Combat::Broadcaster.combatant_upserted(caster_touched.reload, **realtime_broadcast_context) if caster_touched
      ::Combat::Broadcaster.state_changed(@combat_state, **realtime_broadcast_context)
      if chord_runtime_touched && chord_sheet_touched
        Sheets::Runtime::Broadcaster.broadcast_change(
          chord_sheet_touched,
          chord_runtime_touched.reload,
          schedule_id: @schedule.id,
          actor: @current_user,
        )
      end
      log_hostile_casting(@schedule, log_data) if log_data
      render json: { active_interaction: @combat_state.active_interaction }, status: :ok
    end

    # Fim da janela de conjuração hostil.
    #
    # Sem cast segurado (declaração manual do Mestre) a interação é LIMPA, como
    # sempre foi. Com `held_cast`, ela precisa SOBREVIVER um instante em
    # `phase:'resolved'` carregando o `outcome`: quem segurou a conjuração está do
    # outro lado esperando para retomá-la ou falhá-la, e uma interação apagada não
    # diria qual dos dois. Quem limpa, aí, é o disparador (mesmo desenho do
    # Defensor da Tribo).
    def finish_hostile_casting!(current, hc, outcome:)
      hc = hc.merge('outcome' => outcome)
      if truthy_flag?(hc['held_cast'])
        @combat_state.set_active_interaction!(current.merge(
          'phase' => 'resolved',
          'hostile_casting' => hc,
          'pending_responders' => [],
        ))
      else
        @combat_state.clear_active_interaction!
      end
    end

    def truthy_flag?(value)
      [true, 1, '1', 'true'].include?(value)
    end

    # Nome do reator p/ o log/estado. Preferência: CombatCombatant resolvido;
    # senão o Character; senão um rótulo genérico.
    def reactor_display_name(character_id, _hc)
      cc = resolve_combatant_by_identity(character_id)
      return cc.name.to_s if cc&.name.present?

      Character.find_by(id: character_id)&.name.to_s.presence || 'Desistente'
    end

    # Feed server-side do Frustrar Conjuração (SessionLog kind combat).
    # Aviso de QUASE-oferta do Acorde Distrativo: o Bardo estava ao alcance e
    # apto, e só a economia o barrou. Sem isto o cast segue em silêncio e a mesa
    # não distingue "não tinha ninguém" de "o Bardo não tinha mais dado".
    def log_distracting_chord_unavailable(blocked, ip)
      return if @schedule.blank? || Array(blocked).empty?

      caster = Hash(ip['hostile_casting'])['caster_name'].to_s.presence || 'O conjurador'
      Array(blocked).each do |row|
        motivo = row[:reason] == :reaction_used ? 'já usou a reação nesta rodada' : 'está sem dado de Inspiração'
        log = @schedule.session_logs.new(
          kind: :combat,
          actor: row[:name].to_s,
          message: "🎸 #{row[:name]} poderia tocar o Acorde Distrativo contra #{caster}, mas #{motivo}.",
        )
        ::Combat::Broadcaster.log_appended(log, **realtime_broadcast_context) if log.save
      end
    end

    def log_hostile_casting(schedule, data)
      return if schedule.blank? || data.blank?

      reactor = data[:reactor_name].to_s.presence || 'Desistente'
      caster  = data[:caster_name].to_s.presence || 'o conjurador'
      spell   = data[:spell_name].to_s.presence
      # J4 — a janela serve duas famílias; o log nomeia a FEATURE de quem agiu.
      chord = data[:method].to_s == 'distracting_chord'
      emoji = chord ? '🎸' : '🌀'
      # "gastando o espaço sem efeito" só faz sentido quando havia espaço: truque
      # (nível 0) não tem o que gastar.
      level = data[:spell_level]
      slot_note = level.present? && level.to_i.zero? ? '' : ' e o espaço é gasto'

      message =
        case data[:kind]
        when 'ignored'
          "🛡️ #{reactor} não interrompeu a conjuração de #{caster}."
        when 'frustrate_offer'
          "🌀 #{reactor} usa a reação para Frustrar Conjuração de #{caster}: TR de Sabedoria do conjurador."
        when 'chord_offer'
          "🎸 #{reactor} toca um Acorde Distrativo contra #{caster}: " \
            "TR de Sabedoria CD #{data[:dc]} com penalidade de −#{data[:die_roll]}."
        when 'frustrated'
          chord \
            ? "🎸 #{reactor} interrompe #{spell ? "#{spell} de " : ''}#{caster} com o Acorde Distrativo: " \
              "a conjuração falha, a concentração se perde#{slot_note}."
            : "🌀 #{reactor} FRUSTROU #{spell ? "#{spell} de " : ''}#{caster}: a magia falha#{slot_note}."
        when 'proceeds'
          "#{emoji} #{caster} resiste a #{reactor}: a #{spell || 'magia'} prossegue."
        end
      return if message.blank?

      log = schedule.session_logs.new(kind: :combat, actor: reactor, message: message)
      return unless log.save

      ::Combat::Broadcaster.log_appended(log, **realtime_broadcast_context)
    end

    # Tipo/magia do dano do OA (habilita mitigação tipada + Heavy Armor Master no
    # mover). Prioridade: override explícito do respond → 1º rider de ataque
    # ARMAZENADO na interação (`attacks` do PC reator; `npc_attacks` senão). OA de
    # arma única é o caso comum → o primeiro rider tipado basta. Sem tipo em lugar
    # algum → nil (dano cheio, compat retroativa com o front atual).
    def oa_damage_typing(oa, respond_oa)
      oa = {} unless oa.is_a?(Hash)
      respond_oa = respond_oa.respond_to?(:to_h) ? respond_oa.to_h : {}

      dt = respond_oa['damage_type'].presence
      mg = respond_oa.key?('magical') ? ActiveModel::Type::Boolean.new.cast(respond_oa['magical']) : nil

      unless dt
        rider = (Array(oa['attacks']) + Array(oa['npc_attacks'])).find do |a|
          a.is_a?(Hash) && (a['damage_type'] || a[:damage_type]).to_s.strip.present?
        end
        if rider
          dt = (rider['damage_type'] || rider[:damage_type]).to_s
          mg = ActiveModel::Type::Boolean.new.cast(rider['magical'] || rider[:magical]) if mg.nil?
        end
      end

      { damage_type: dt, magical: !!mg }
    end

    # O responder do OA já respondeu? (idempotência adicional à fase).
    def oa_responder_already_responded?(current)
      character_id = respond_params['character_id'].to_s
      responder = Array(current['pending_responders']).find { |r| r['character_id'].to_s == character_id }
      responder && [true, 1, '1', 'true'].include?(responder['responded'])
    end

    # Resolve o CombatCombatant do MOVER. Preferência:
    #   1) `opportunity_attack.mover_combatant_id` (id do CombatCombatant), quando presente;
    #   2) `target_ids.first` casado contra `id` do CombatCombatant; senão
    #   3) `target_ids.first` casado contra `combatable_id` (characterId / npcId).
    def resolve_mover_combatant(payload)
      oa = payload['opportunity_attack'] || {}

      mcid = oa['mover_combatant_id']
      if mcid.present?
        cc = @combat_state.combat_combatants.find_by(id: mcid)
        return cc if cc
      end

      resolve_combatant_by_identity(Array(payload['target_ids']).first)
    end

    # Resolve o CombatCombatant do REATOR via `source_id` (reator identity).
    def resolve_reactor_combatant(payload)
      resolve_combatant_by_identity(payload['source_id'])
    end

    # Casa um identity (string) contra `id` do CombatCombatant e, em fallback,
    # contra `combatable_id` (characterId / combat_npc id).
    def resolve_combatant_by_identity(identity)
      return nil if identity.blank?

      id = identity.to_s
      # AO/reator NPC: o front (resolveTargetIdentity) devolve `npc-<CombatNpc.id>`
      # (ex.: 'npc-47') como identidade — o combatable_id cru é 47. Sem tratar o
      # prefixo, o reator NPC não resolvia e o consumo da reação (miss/respond) era
      # pulado. PC continua resolvendo por combatable_id (character_id).
      npc_id = id.start_with?('npc-') ? id.delete_prefix('npc-') : nil
      # ⚠️ `pc-<n>` é o id de COMBATENTE do front, e o `n` é a PK DESTA tabela —
      # não o characterId. O contrato está em `combatMappers.combatantIdFromApi`:
      # `${type}-${api.id}` com `api.id` = combat_combatants.id (e o caminho de
      # volta é `numericIdFromCombatantId`). Faltava esta metade: a Personalidade
      # Forte gravava `aggressor_combatant_id:'pc-867'`, o respond fazia
      # find_by(id: 'pc-867') → nil e devolvia 422 "agressor não está mais no
      # combate" a CADA clique — o botão parecia morto (19/08).
      #
      # NÃO cair para `combatable_id` no ramo `pc-`: um id de PERSONAGEM que por
      # acaso coincida com uma PK resolveria a criatura ERRADA, e alvo errado em
      # silêncio é pior que o 422, que ao menos é alto.
      pc_id = id.start_with?('pc-') ? id.delete_prefix('pc-') : nil

      @combat_state.combat_combatants.find_by(id: id) ||
        @combat_state.combat_combatants.find_by(combatable_id: id) ||
        # `npc-<n>`: DOIS produtores. `resolveTargetIdentity` manda o CombatNpc.id
        # (interpretação documentada, primeiro) e o `turnOrder` manda a PK.
        (npc_id && @combat_state.combat_combatants.find_by(combatable_type: 'CombatNpc', combatable_id: npc_id)) ||
        (npc_id && @combat_state.combat_combatants.find_by(id: npc_id)) ||
        (pc_id && @combat_state.combat_combatants.find_by(id: pc_id))
    end

    # Identidade do combatente no espaço que o FRONT usa no `turnOrder`
    # (`combatantIdFromApi`: `pc-<id>` / `npc-<id>`, com o id DESTA tabela).
    #
    # É essa string que vai no `conditionSourceByActor.actorKey`, de onde sai a
    # regra pareada da Personalidade Forte. Gravar `cc.id` cru (só o número) não
    # casa com nada que o front conheça: a marca existiria, a reação seria gasta
    # e nenhum ataque mudaria. O leitor do front é tolerante
    # (`combatantIdentityKeys` aceita combatente, personagem e token), mas o
    # escritor tem que ser canônico.
    def combatant_identity_key(cc)
      return nil if cc.nil?

      prefix = cc.combatable_type == 'CombatNpc' ? 'npc' : 'pc'
      "#{prefix}-#{cc.id}"
    end

    def respond_error_message(err)
      {
        not_found: 'nenhuma interação activa',
        invalid_character: 'character_id ausente',
        not_pending: 'este personagem não está pendente nesta interação',
        invalid_roll: 'defender_roll inválido',
        invalid_skill: 'perícia de defesa inválida',
        invalid_phase: 'fase inválida para esta resposta',
        invalid_response: 'resposta inválida para esta interação',
      }.fetch(err, 'resposta inválida')
    end

    def respond_error_status(err)
      err == :not_found ? :unprocessable_entity : :unprocessable_entity
    end
  end
end
