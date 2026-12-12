module Api::V1::Player::Combat
  # Endpoints dos combatentes (turn order).
  #
  #   GET    /schedules/:schedule_id/combat_combatants
  #   POST   /schedules/:schedule_id/combat_combatants
  #   PATCH  /schedules/:schedule_id/combat_combatants/:id
  #   DELETE /schedules/:schedule_id/combat_combatants/:id
  #   POST   /schedules/:schedule_id/combat_combatants/reorder
  #   POST   /schedules/:schedule_id/combat_combatants/:id/apply_damage
  #   POST   /schedules/:schedule_id/combat_combatants/:id/heal
  #   POST   /schedules/:schedule_id/combat_combatants/:id/record_death_save
  #
  # Leitura: membro do grupo OU DM.
  # Mutação: APENAS DM.
  class CombatCombatantsController < BaseController
    # Teto defensivo: uma resolucao real usa 2-4 ops (limpar pending + gravar
    # resultado). Numero alto so viria de cliente com bug ou abuso.
    MAX_TURN_STATE_OPS = 32

    before_action :authorize_write!, except: [:index, :update, :turn_state, :record_death_save, :apply_typed_damage, :resolve_pending_save, :roll_pending_save, :roll_initiative, :consume_bardic_inspiration, :resolve_spell]
    before_action :ensure_combat_state!, only: [:create, :reorder]
    before_action :set_combatant,
                  only: [:update, :turn_state, :destroy, :apply_damage, :apply_typed_damage, :resolve_pending_save, :roll_pending_save, :roll_initiative, :consume_bardic_inspiration, :heal, :record_death_save, :resolve_spell]
    before_action :authorize_combatant_update!, only: [:update]
    before_action :authorize_roll_initiative!, only: [:roll_initiative]
    before_action :trace_apply_typed_damage_received!, only: [:apply_typed_damage]
    before_action :authorize_apply_typed_damage!, only: [:apply_typed_damage]
    before_action :authorize_record_death_save!, only: [:record_death_save]
    before_action :authorize_consume_bardic_inspiration!, only: [:consume_bardic_inspiration]
    before_action :authorize_turn_state_ops!, only: [:turn_state]
    before_action :authorize_resolve_spell!, only: [:resolve_spell]

    def index
      cs = @schedule.combat_state
      collection = cs ? cs.combat_combatants.order(:position) : []
      render json: { combatants: ::Combat::Serializers.combatants(collection) }, status: :ok
    end

    # Body: {
    #   combatant: {
    #     type: 'pc' | 'npc',
    #     combatable_id: <Character.id ou CombatNpc.id>,
    #     initiative: 15,
    #     initiative_bonus: 2,
    #     position: 0,        # opcional; default = append no fim
    #     # campos opcionais — se ausentes para PC, copia de Sheet
    #     hp_current, hp_max, ac, ...
    #   }
    # }
    def create
      attrs = combatant_params
      combatable = resolve_combatable(attrs[:type], attrs[:combatable_id])
      return render(json: { error: 'combatable inválido' }, status: :unprocessable_entity) unless combatable

      next_position = attrs[:position].presence&.to_i || (@combat_state.combat_combatants.maximum(:position).to_i + 1)
      defaults = defaults_for(combatable)

      build_attrs = {
        combat_state: @combat_state,
        combatable: combatable,
        position: next_position,
        name: attrs[:name].presence || defaults[:name],
        initiative: parse_initiative_param(attrs[:initiative]),
        initiative_bonus: attrs.key?(:initiative_bonus) ? attrs[:initiative_bonus].to_i : defaults[:initiative_bonus].to_i,
        tie_break_dex: attrs.key?(:tie_break_dex) ? attrs[:tie_break_dex].to_i : defaults[:tie_break_dex].to_i,
        hp_current: attrs[:hp_current].presence&.to_i || defaults[:hp_current],
        hp_max: attrs[:hp_max].presence&.to_i || defaults[:hp_max],
        # CA de PC é AUTORITATIVA do summary (Defesa sem Armadura, escudo, feats,
        # itens mágicos) — ignora o `ac` que o front ECOA no create, que podia
        # chegar STALE (ex.: escudo equipado depois) e congelar um valor antigo no
        # snapshot do combatente. NPC/genérico continuam honrando o `ac` enviado (o
        # Mestre pode customizar). Override de CA em combate vem por PATCH #update.
        ac: combatable.is_a?(Character) ? defaults[:ac] : (attrs[:ac].presence&.to_i || defaults[:ac]),
        temp_hp: attrs[:temp_hp].presence&.to_i || 0,
      }

      combatant = CombatCombatant.new(build_attrs)
      if combatant.save
        ::Combat::Broadcaster.combatant_upserted(combatant)
        render json: { combatant: ::Combat::Serializers.combatant(combatant) }, status: :created
      else
        render json: { errors: combatant.errors.full_messages }, status: :unprocessable_entity
      end
    rescue ActiveRecord::RecordNotUnique
      render json: { error: 'position já ocupada — use reorder ou outro index' }, status: :conflict
    end

    def update
      combat_state = @combatant.combat_state
      attrs = combatant_update_params.to_h
      # LOCK + reload ANTES de materializar turn_state: `apply_reaction_round_lock!`
      # constrói o turn_state INTEIRO a partir do lido — sem serializar com o
      # endpoint de ops granulares, um PATCH concorrente (ex.: gasto de reação do
      # Bardo disparado junto com a op que apaga a decisão e grava o recibo)
      # commitava por cima e RESSUSCITAVA as chaves que a op apagou (caso Fritz,
      # 18/08: pending zumbi prendeu a fila de TRs até o teto de 90s). Mesmo
      # desenho do `consume_bardic_inspiration` logo abaixo.
      updated = false
      @combatant.with_lock do
        @combatant.reload
        # O cliente PREVÊ +1 em `turn_state_rev` a cada PATCH que leva `turn_state`
        # (combatSessionReducer), mas o `bump_turn_state_rev` só conta quando o hash
        # MUDA. Uma escrita igual à gravada deixava o cliente adiantado, e o eco
        # seguinte — o da virada, que zera `actions_used` — era descartado como velho
        # (sessão 90, 14/09: ação e bônus apareciam gastos no turno novo). Lido ANTES
        # da trava de reação, que materializa o turn_state sem o cliente ter mandado.
        client_sent_turn_state = attrs.key?('turn_state')
        apply_reaction_round_lock!(attrs)
        @combatant.turn_state_will_change! if client_sent_turn_state
        updated = @combatant.update(attrs)
      end
      if updated
        if @combatant.saved_change_to_initiative? || @combatant.saved_change_to_tie_break_dex?
          ::Combat::SortInitiativePositionsService.call(combat_state: combat_state.reload)
          @combatant.reload
          ::Combat::Broadcaster.state_changed(combat_state.reload)
          combat_state.combat_combatants.order(:position).each do |c|
            ::Combat::Broadcaster.combatant_upserted(c)
          end
        else
          ::Combat::Broadcaster.combatant_upserted(@combatant)
        end
        render json: { combatant: ::Combat::Serializers.combatant(@combatant) }, status: :ok
      else
        render json: { errors: @combatant.errors.full_messages }, status: :unprocessable_entity
      end
    end

    # A INICIATIVA rolada no SERVIDOR (doc 32, item 2): o d20 sai do `Dados::Rola` (fonte segura, selada), nunca do
    # navegador. Body opcional: { advantage: 'advantage' } (Instinto Selvagem). O jogador só rola a do PRÓPRIO
    # combatente, e só uma vez (de nil para o valor); o DM rola e rerrola qualquer um.
    def roll_initiative
      combat_state = @combatant.combat_state
      bonus = @combatant.initiative_bonus.to_i
      vantagem = params[:advantage].to_s == 'advantage'
      sinal = bonus.negative? ? bonus.to_s : "+#{bonus}"
      expressao = "#{vantagem ? '2d20kh1' : '1d20'}#{bonus.zero? ? '' : sinal}"
      rolagem = nil
      ja_rolada = false
      @combatant.with_lock do
        @combatant.reload
        if !site_or_table_dm? && !@combatant.initiative.nil?
          ja_rolada = true
          next
        end
        rolagem = ::Dados::Rola.call(
          expressao: expressao,
          chave: "combate:#{combat_state.id}:ini:#{@combatant.id}:#{SecureRandom.hex(6)}",
          fonte: :segura,
          contexto: { 'tipo' => 'iniciativa', 'combatente' => @combatant.id, 'usuario' => @current_user.id },
        )
        @combatant.update!(initiative: rolagem.total)
      end
      return render json: { error: 'a iniciativa deste combatente já foi rolada' }, status: :conflict if ja_rolada

      ::Combat::SortInitiativePositionsService.call(combat_state: combat_state.reload)
      @combatant.reload
      ::Combat::Broadcaster.state_changed(combat_state.reload)
      combat_state.combat_combatants.order(:position).each { |c| ::Combat::Broadcaster.combatant_upserted(c) }

      grupo = rolagem.dados.first
      d20 = grupo['mantidos'].first
      descartada = vantagem ? (grupo['rolagens'] - [d20]).first || d20 : nil
      faces = descartada ? "d20[#{grupo['rolagens'].join('|')}]" : "d20(#{d20})"
      render json: {
        combatant: ::Combat::Serializers.combatant(@combatant),
        roll: {
          total: rolagem.total,
          d20: d20,
          d20_alt: descartada,
          bonus: bonus,
          advantage: vantagem ? 'advantage' : nil,
          breakdown: "#{faces}#{bonus.zero? ? '' : " #{sinal}"} = #{rolagem.total}",
          selo: ::SessionFeed::RolagemDoServidor.selo(rolagem),
        }.compact,
      }, status: :ok
    end

    # O d20 do TR pendente rolado no SERVIDOR, SEM aplicar (a fase 1 da Inspiração Bárdica: o alvo vê a face antes de
    # decidir). A chave é a do card do TR: o `resolve_pending_save` seguinte relê a MESMA rolagem.
    # Body: { save_id, card_roll_group_id, advantage }.
    def roll_pending_save
      result = ::Combat::PendingSaveResolutionService.call(
        combatant: @combatant,
        current_user: @current_user,
        save_id: params[:save_id],
        card_roll_group_id: params[:card_roll_group_id],
        advantage: params[:advantage],
        somente_rolar: true,
      )
      if result.success?
        render json: { save_id: result.result[:save_id], roll: result.result[:roll] }, status: :ok
      else
        status = result.errors.key?(:authorization) ? :forbidden :
          (result.errors.key?(:conflict) ? :conflict : :unprocessable_entity)
        render json: { errors: result.errors.full_messages }, status: status
      end
    end

    def destroy
      cid = @combatant.id
      sid = @schedule.id
      @combatant.destroy!
      ::Combat::Broadcaster.combatant_destroyed(schedule_id: sid, combatant_id: cid)
      render json: { id: cid }, status: :ok
    end

    # Body: { ordered_combatant_ids: [12, 7, 9, ...] }
    def reorder
      result = ::Combat::ReorderService.call(
        combat_state: @combat_state,
        ordered_combatant_ids: params[:ordered_combatant_ids],
        current_user: @current_user,
      )
      if result.success?
        # Reorder muda position de TODOS — emite N upserts. Front consolida
        # via dedupe por id no reducer.
        result.result.each { |c| ::Combat::Broadcaster.combatant_upserted(c) }
        render json: { combatants: ::Combat::Serializers.combatants(result.result) }, status: :ok
      else
        render json: { errors: result.errors.full_messages }, status: :unprocessable_entity
      end
    end

    # Body: { amount: 7, damage_type?: 'cortante', magical?: false, attack_kind?: 'normal'|'critical' }
    # `damage_type`/`magical` habilitam a mitigação tipada + Heavy Armor Master no
    # DamageService. Ausentes → dano cheio (:normal), compat retroativa.
    def apply_damage
      result = ::Combat::DamageService.call(
        combatant: @combatant,
        amount: params[:amount],
        current_user: @current_user,
        damage_type: params[:damage_type].presence,
        magical: ActiveModel::Type::Boolean.new.cast(params[:magical]),
        attack_kind: params[:attack_kind].presence || 'normal',
      )
      if result.success?
        payload = result.result
        ::Combat::Broadcaster.combatant_upserted(payload[:combatant])
        render json: {
          combatant: ::Combat::Serializers.combatant(payload[:combatant]),
          damage_applied: payload[:damage_applied],
          concentration_check_required: payload[:concentration_check_required],
          concentration_dc: payload[:concentration_dc],
        }, status: :ok
      else
        render json: { errors: result.errors.full_messages }, status: :unprocessable_entity
      end
    end

    # SERVER-AUTHORITATIVE — ataque MULTI-PARCELA tipado. A mitigação por
    # resistência/imunidade/vulnerabilidade do ALVO é feita no SERVIDOR (que tem a
    # ficha do alvo via summary = raça + itens + feats), resolvendo o bug de
    # multiplayer (o cliente do ATACANTE não tem os dados de defesa do alvo).
    # Body: {
    #   parcels: [{ amount:, damage_type?, magical? }],
    #   attack_kind?: 'normal'|'critical',
    #   extra_resistances?: [String], extra_immunities?: [String]  # condicionais do front (Fúria/Cicatriz/Elemental)
    # }
    def apply_typed_damage
      result = ::Combat::TypedDamageService.call(
        combatant: @combatant,
        parcels: apply_typed_damage_parcels,
        current_user: @current_user,
        attack_kind: params[:attack_kind].presence || 'normal',
        extra_resistances: Array(params[:extra_resistances]),
        extra_immunities: Array(params[:extra_immunities]),
      )
      if result.success?
        payload = result.result
        event = ::Combat::Broadcaster.combatant_upserted(
          payload[:combatant],
          command_id: typed_damage_trace[:command_id],
          client_id: typed_damage_trace[:client_id],
        )
        trace_apply_typed_damage(
          stage: 'command_persisted',
          outcome: 'succeeded',
          event_id: event&.dig(:event_id),
        )
        render json: {
          combatant: ::Combat::Serializers.combatant(payload[:combatant]),
          damage_applied: payload[:damage_applied],
          damage_raw: payload[:damage_raw],
          breakdown: payload[:breakdown],
          death_save_failures_added: payload[:death_save_failures_added],
          concentration_check_required: payload[:concentration_check_required],
          concentration_dc: payload[:concentration_dc],
          realtime: {
            commandId: typed_damage_trace[:command_id],
            clientId: typed_damage_trace[:client_id],
            eventId: event&.dig(:event_id),
          }.compact,
        }, status: :ok
      else
        trace_apply_typed_damage(stage: 'command_rejected', outcome: 'rejected', error_class: 'validation_failed')
        render json: { errors: result.errors.full_messages }, status: :unprocessable_entity
      end
    end

    # Gasta o dado de Inspiracao Bardica do combatente sob LOCK.
    #
    # O consumo precisa ser server-authoritative porque `turn_state` e gravado por
    # substituicao integral: um `combatant_upserted` atrasado (ex.: PATCH de dano
    # com snapshot anterior) pode repor um dado ja gasto, e o portador usaria de
    # novo. Aqui a leitura e a remocao acontecem na mesma transacao, entao a
    # segunda tentativa recebe 409.
    def consume_bardic_inspiration
      combatant = @combatant
      return render json: { errors: 'combatente inexistente' }, status: :not_found if combatant.nil?

      consumed = nil
      combatant.with_lock do
        combatant.reload
        ts = Hash(combatant.turn_state)
        consumed = ts['bardicInspiration']
        break unless consumed.is_a?(Hash)

        combatant.update!(turn_state: ts.except('bardicInspiration', 'pendingBardicInspiration'))
      end

      unless consumed.is_a?(Hash)
        return render json: { errors: 'sem dado de Inspiracao Bardica para gastar' }, status: :conflict
      end

      trace = Realtime::Telemetry.request_context(request)
      event = ::Combat::Broadcaster.combatant_upserted(
        combatant,
        command_id: trace[:command_id],
        client_id: trace[:client_id],
      )
      render json: {
        combatant: ::Combat::Serializers.combatant(combatant),
        die: consumed['die'],
        realtime: {
          commandId: trace[:command_id],
          clientId: trace[:client_id],
          eventId: event&.dig(:event_id),
        }.compact,
      }, status: :ok
    end

    # MUTACAO GRANULAR do turn_state — ops atomicas e versionadas.
    #
    # Body: { ops: [{op:'set'|'merge'|'delete', key:, value?}, ...], base_rev?: N }
    #
    # Existe para acabar com a classe de bug do REPLACE integral: com `PATCH
    # combatant { turn_state: {...} }`, duas escritas concorrentes se desfazem —
    # a que chega por ultimo foi montada sobre uma leitura anterior e RESSUSCITA
    # as chaves que a primeira apagou (foi assim que um TR imposto ficou preso
    # quando o alvo gastou a Inspiracao Bardica). Aqui o cliente manda a INTENCAO
    # e o servidor aplica sobre o estado fresco, sob lock.
    #
    # `base_rev` e opcional: mande quando a op depende do que voce leu ("gasta o
    # dado que eu vi") e queira 409 em vez de gravar sobre premissa velha. Ops
    # idempotentes (delete de pending) podem omitir.
    def turn_state
      ops = params[:ops]
      ops = ops.respond_to?(:to_unsafe_h) ? ops.to_unsafe_h.values : ops
      unless ops.is_a?(Array)
        return render json: { errors: 'ops deve ser um array' }, status: :unprocessable_entity
      end
      if ops.size > MAX_TURN_STATE_OPS
        return render json: { errors: "no maximo #{MAX_TURN_STATE_OPS} ops por chamada" },
                      status: :unprocessable_entity
      end

      begin
        @combatant.apply_turn_state_ops!(ops, base_rev: params[:base_rev])
      rescue CombatCombatant::TurnStateRevisionConflict => e
        return render json: {
          errors: e.message,
          combatant: ::Combat::Serializers.combatant(@combatant.reload),
        }, status: :conflict
      rescue ArgumentError => e
        return render json: { errors: e.message }, status: :unprocessable_entity
      end

      trace = Realtime::Telemetry.request_context(request)
      event = ::Combat::Broadcaster.combatant_upserted(
        @combatant,
        command_id: trace[:command_id],
        client_id: trace[:client_id],
      )
      render json: {
        combatant: ::Combat::Serializers.combatant(@combatant),
        realtime: {
          commandId: trace[:command_id],
          clientId: trace[:client_id],
          eventId: event&.dig(:event_id),
        }.compact,
      }, status: :ok
    end

    # Resolve um pendingTargetSave de DANO. O browser envia apenas o d20 e a
    # identidade do pending; CD, bonus, dano e regra de metade sao lidos do
    # turn_state persistido. O servico faz lock e altera HP + limpa pending +
    # grava log na mesma transacao, evitando dupla resolucao por abas/aparelhos.
    def resolve_pending_save
      trace = Realtime::Telemetry.request_context(request)
      result = ::Combat::PendingSaveResolutionService.call(
        combatant: @combatant,
        current_user: @current_user,
        # O d20 NÃO vem do cliente: o serviço rola no servidor (ou relê a rolagem do `roll_pending_save`).
        save_id: params[:save_id],
        card_roll_group_id: params[:card_roll_group_id],
        bardic_bonus: params[:bardic_bonus],
        advantage: params[:advantage],
      )

      if result.success?
        payload = result.result
        event = ::Combat::Broadcaster.combatant_upserted(
          payload[:combatant],
          command_id: trace[:command_id],
          client_id: trace[:client_id],
        )
        ::Combat::Broadcaster.log_appended(
          payload[:log],
          command_id: trace[:command_id],
          client_id: trace[:client_id],
        )
        broadcast_save_prompt_resolved(payload[:save], payload[:card_roll_group_id], trace)

        render json: {
          combatant: ::Combat::Serializers.combatant(payload[:combatant]),
          log: ::Combat::Serializers.log(payload[:log]),
          save: payload[:save],
          save_id: payload[:save_id],
          card_roll_group_id: payload[:card_roll_group_id],
          damage_applied: payload[:damage_applied],
          damage_raw: payload[:damage_raw],
          breakdown: payload[:breakdown],
          death_save_failures_added: payload[:death_save_failures_added],
          concentration_check_required: payload[:concentration_check_required],
          concentration_dc: payload[:concentration_dc],
          realtime: {
            commandId: trace[:command_id],
            clientId: trace[:client_id],
            eventId: event&.dig(:event_id),
          }.compact,
        }, status: :ok
      else
        status = result.errors.key?(:authorization) ? :forbidden :
          (result.errors.key?(:conflict) ? :conflict : :unprocessable_entity)
        render json: { errors: result.errors.full_messages }, status: status
      end
    end

    # Body: { amount: 5 }
    def heal
      @combatant.heal!(params[:amount].to_i)
      ::Combat::Broadcaster.combatant_upserted(@combatant)
      render json: { combatant: ::Combat::Serializers.combatant(@combatant) }, status: :ok
    rescue ArgumentError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    # Body: { kind: 'success' | 'failure' }
    def record_death_save
      @combatant.record_death_save!(params[:kind].to_s.to_sym)
      ::Combat::Broadcaster.combatant_upserted(@combatant)
      render json: { combatant: ::Combat::Serializers.combatant(@combatant) }, status: :ok
    rescue ArgumentError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    # Fase 6F — Body: { passed: bool, dc: Integer (opcional, p/ broadcast) }
    # Resolve o concentration save após apply_damage. Se passed=false:
    #   - seta is_concentrating=false
    #   - emite broadcast `concentration_broken` para a UI
    # Se passed=true: apenas confirma (sem mudança).
    def record_concentration_save
      passed = ActiveModel::Type::Boolean.new.cast(params[:passed])
      dc     = params[:dc].present? ? params[:dc].to_i : nil
      spell  = @combatant.concentration_spell

      if passed
        render json: { combatant: ::Combat::Serializers.combatant(@combatant), passed: true, dc: dc }, status: :ok
      else
        @combatant.update!(is_concentrating: false, concentration_spell: nil)
        ::Combat::Broadcaster.concentration_broken(@combatant, spell_name: spell, dc: dc)
        ::Combat::Broadcaster.combatant_upserted(@combatant)
        render json: { combatant: ::Combat::Serializers.combatant(@combatant), passed: false, dc: dc }, status: :ok
      end
    end

    # Fase 6D — Body: { slot_level: Integer, spell_name: 'Hold Person' (opcional) }
    # Decrementa o spell_slots_used da SheetRuntimeState do PC e cria
    # SessionLog para o front exibir. NPCs não consomem slots (têm spell DCs
    # mas não slot tracking — usam "/dia" próprio).
    def cast_spell
      if @combatant.combatable_type != 'Character'
        return render(json: { error: 'apenas PCs consomem spell slots no tracker' },
                      status: :unprocessable_entity)
      end

      sheet = @combatant.combatable&.sheet
      return render(json: { error: 'PC sem ficha vinculada' }, status: :unprocessable_entity) unless sheet

      result = ::Combat::CastSpellService.call(
        sheet: sheet,
        slot_level: params[:slot_level].to_i,
        spell_name: params[:spell_name].presence
      )
      if result.success?
        ::Combat::Broadcaster.combatant_upserted(@combatant)
        render json: {
          combatant: ::Combat::Serializers.combatant(@combatant),
          runtime: result.result[:runtime].as_payload
        }, status: :ok
      else
        render json: { errors: result.errors.full_messages }, status: :unprocessable_entity
      end
    end

    # Doc 56 — SERVER-AUTH: a conjuração resolvida pelo núcleo das regras (o mesmo TS do jogo, no mini_racer). O
    # combatente da rota é o CONJURADOR. Body: {
    #   spell: 'fireball' (o apiIndex; só as magias do núcleo), slot_level: 3,
    #   target_ids: [combatant_id, ...], choice?: 'sab' (Bruxaria), point?: { x, y } (metros),
    #   interruption?: { attack: { total, natural?, attacker? } } (Escudo),
    #   pact?: true (o espaço do pacto do Bruxo), spend_slot?: false (Fase 2: o padrão é o SERVIDOR gastar o espaço)
    # }
    # → 200 { resolution: { spell, events, seed, dice_used }, combatants: [...], runtime? (a ficha depois do gasto) }
    # · 422 { errors } (recusa da regra)
    # · 503 { errors } (o núcleo não está disponível neste servidor: o cliente usa o caminho local).
    def resolve_spell
      result = ::Combat::ResolveSpellService.call(
        combat_state: @combatant.combat_state,
        caster: @combatant,
        spell: params.require(:spell),
        slot_level: params[:slot_level],
        target_ids: Array(params[:target_ids]),
        choice: params[:choice],
        point: params[:point].respond_to?(:permit) ? params[:point].permit(:x, :y) : nil,
        interruption: params[:interruption].respond_to?(:permit) ? params[:interruption].permit(attack: [:total, :natural, :attacker]) : nil,
        current_user: @current_user,
        spend_slot: params[:spend_slot].to_s != 'false',
        pact: params[:pact].to_s == 'true',
      )
      unless result.success?
        return render json: { errors: result.errors.full_messages }, status: :unprocessable_entity
      end

      r = result.result
      r[:combatants].each { |c| ::Combat::Broadcaster.combatant_upserted(c) }
      ::Combat::Broadcaster.spell_resolved(@schedule.id, caster_id: @combatant.id, spell: r[:spell], events: r[:events], seed: r[:seed])
      render json: {
        resolution: r.slice(:spell, :events, :seed, :dice_used),
        combatants: ::Combat::Serializers.combatants(r[:combatants]),
        runtime: r[:runtime],
      }.compact, status: :ok
    rescue ::Regras::Magias::Indisponivel => e
      render json: { errors: "núcleo das regras indisponível: #{e.message}" }, status: :service_unavailable
    rescue ActionController::ParameterMissing => e
      render json: { errors: e.message }, status: :unprocessable_entity
    end

    private

    # Autz do resolve_spell: o DM sempre; o jogador só com o PRÓPRIO combatente (o PC ou o invocado dele) e, fora o
    # Escudo (reação), só na vez dele.
    def authorize_resolve_spell!
      return if site_or_table_dm?
      if player_owns_combatant? && (params[:spell].to_s == 'shield' || current_turn_combatant&.id == @combatant.id)
        return
      end

      render json: { error: 'apenas o DM ou o dono do conjurador, na vez dele, resolve a magia' }, status: :forbidden
    end

    def ensure_combat_state!
      @combat_state = @schedule.combat_state
      render(json: { error: 'inicie o combate antes' }, status: :unprocessable_entity) unless @combat_state
    end

    def set_combatant
      cs = @schedule.combat_state
      @combatant = cs&.combat_combatants&.find_by(id: params[:id])
      render(json: { error: 'combatant não encontrado' }, status: :not_found) unless @combatant
    end

    def combatant_params
      params.require(:combatant).permit(
        :type, :combatable_id, :name, :initiative, :initiative_bonus, :tie_break_dex, :position,
        :hp_current, :hp_max, :ac, :temp_hp,
      )
    end

    def combatant_update_params
      params.require(:combatant).permit(
        :name, :initiative, :initiative_bonus, :tie_break_dex, :hp_current, :hp_max, :ac, :temp_hp,
        :is_delayed, :is_concentrating, :concentration_spell, :is_stabilized, :is_dead,
        conditions: [[:id, :turns_left]],
        actions_used: [:action, :bonus_action, :movement, :reaction],
        death_saves: [:successes, :failures],
      ).tap do |p|
        # `permit` deixa `conditions` como array de Hashes restritos; converter
        # para array simples de Hash (string keys) para casar com o schema JSONB.
        p[:conditions] = p[:conditions].map { |c| c.to_h.transform_keys(&:to_s) } if p[:conditions]
        p[:actions_used] = p[:actions_used].to_h.transform_keys(&:to_s) if p[:actions_used]
        p[:death_saves]  = p[:death_saves].to_h.transform_keys(&:to_s)  if p[:death_saves]

        # turn_state — válvula genérica OPACA: aceita JSON aninhado arbitrário.
        # `permit(turn_state: {})` só liberaria um nível, então puxamos o hash
        # cru via to_unsafe_h (espelha o tratamento dos demais jsonb acima).
        if params.dig(:combatant, :turn_state)
          ts = params[:combatant][:turn_state]
          p[:turn_state] = ts.respond_to?(:to_unsafe_h) ? ts.to_unsafe_h : ts
        end
      end
    end

    # Houserule "1 reação por RODADA" (Protetor Tribal e demais reações via pipe
    # active_interaction): ao usar a reação, o respond grava `reactionUsedRound`
    # (a rodada do uso) no turn_state e marca `actions_used.reaction=true`. A
    # reação fica GASTA até o FIM dessa rodada — inclusive no turno do próprio
    # reator. `reset_turn_actions!` (virada server-side) já respeita isso.
    #
    # O PROBLEMA que esta trava resolve: ao virar o turno o front faz um reset
    # DEFENSIVO, reescrevendo `actions_used`/`turn_state` INTEIROS (REPLACE) via
    # este endpoint. Como o front não conhece `reactionUsedRound` (marcador
    # SERVER-OWNED, nunca enviado por ele), esse PATCH (a) apaga o marcador do
    # turn_state e (b) zera `reaction` — "recarregando" a reação no mesmo round.
    # Aqui blindamos ambos enquanto a rodada da sessão <= a rodada gravada:
    #   1) preserva o marcador se o PATCH reescreveu o turn_state sem ele;
    #   2) força `actions_used['reaction'] = true`.
    # Numa RODADA NOVA (round > gravado) o marcador já foi limpo pela virada →
    # `used_round` nil → esta trava não interfere e a reação recarrega normal.
    #
    # STAMP (unificação da economia de reação): além de PROTEGER um carimbo vivo,
    # este endpoint agora CARIMBA `reactionUsedRound` quando um #update do front
    # TRANSICIONA `actions_used.reaction` false→true sem carimbo vivo. Assim
    # QUALQUER caminho que consome reação (funil de ações, AO manual do Mestre,
    # retaliação) nasce round-locked server-side — sem o front conhecer o marcador
    # (server-owned). Antes só `consume_reaction!` (pipe active_interaction)
    # carimbava, e os caminhos otimistas do front ficavam sem lock (reação presa
    # via o antigo `turn_state.reaction`, que ninguém limpava).
    def apply_reaction_round_lock!(p)
      existing_ts = @combatant.turn_state.is_a?(Hash) ? @combatant.turn_state : {}
      used_round  = existing_ts['reactionUsedRound']
      cur_round   = @combatant.combat_state&.round
      return unless cur_round.is_a?(Integer)

      live_stamp = used_round.is_a?(Integer) && cur_round <= used_round

      # PROTECT: já há carimbo vivo desta rodada → blinda contra o reset defensivo
      # do front (REPLACE de actions_used/turn_state), que desconhece o marcador.
      if live_stamp
        if p[:turn_state].is_a?(Hash) && !p[:turn_state].key?('reactionUsedRound')
          p[:turn_state]['reactionUsedRound'] = used_round
        end
        p[:actions_used]['reaction'] = true if p[:actions_used].is_a?(Hash)
        return
      end

      # STAMP: PATCH com reaction=true sem carimbo vivo → nasce o round-lock.
      #
      # TRANSIÇÃO EFETIVA, não literal: a flag persistida só é limpa no início
      # do turno do PRÓPRIO combatente, e o reset da rodada do gasto é bloqueado
      # pelo carimbo vivo — então `true` com carimbo MORTO é flag STALE (pela
      # regra da mesa a reação já recarregou na virada). Um gasto novo nesta
      # rodada PRECISA carimbar mesmo assim; o gate literal (persistido falsy)
      # deixava o Bardo reagir infinitas vezes (caso Fritz, R154: gastos nunca
      # carimbavam porque a flag da R153 seguia true). O re-carimbo espúrio de
      # PATCH defensivo da MESMA rodada continua bloqueado pelo ramo PROTECT
      # acima (carimbo vivo retorna antes de chegar aqui).
      return unless p[:actions_used].is_a?(Hash) && reaction_flag_truthy?(p[:actions_used]['reaction'])

      # Materializa turn_state do existente para não zerar outras chaves quando o
      # PATCH mandou só actions_used.
      ts = p[:turn_state].is_a?(Hash) ? p[:turn_state] : existing_ts.dup
      ts['reactionUsedRound'] = cur_round
      p[:turn_state] = ts
    end

    def reaction_flag_truthy?(v)
      ActiveModel::Type::Boolean.new.cast(v) == true
    end

    def resolve_combatable(type, id)
      case type.to_s
      when 'pc'  then Character.find_by(id: id)
      when 'npc' then CombatNpc.find_by(id: id, schedule_id: @schedule.id)
      end
    end

    def defaults_for(combatable)
      case combatable
      when Character
        sheet = combatable.sheet
        # Tenta consumir o summary (que já agrega feats: Alerta init, AC bonus,
        # speed bonus, etc.). Se falhar (sheet nil ou erro), cai no caminho
        # legado com DEX cru. Comportamento backward-compatible.
        sd = build_combat_defaults_from_summary(sheet)
        if sd
          { name: combatable.name }.merge(sd)
        else
          dex = character_dex_score(sheet)
          {
            name: combatable.name,
            hp_current: sheet&.hp_current.to_i,
            hp_max:     sheet&.hp_max.to_i,
            ac:         10,
            initiative_bonus: ((dex - 10) / 2.0).floor,
            tie_break_dex: dex,
          }
        end
      when CombatNpc
        st = combatable.stats || {}
        raw = st['dex'] || st[:dex]
        dex = raw.to_i
        dex = 10 unless dex.positive?
        bonus = ((dex - 10) / 2.0).floor
        {
          name: combatable.name,
          hp_current: combatable.hp_current,
          hp_max:     combatable.hp_max,
          ac:         combatable.ac,
          initiative_bonus: bonus,
          tie_break_dex: dex,
        }
      else
        { name: 'Combatente', hp_current: 0, hp_max: 0, ac: 10, initiative_bonus: 0, tie_break_dex: 10 }
      end
    end

    # Constrói defaults de combat a partir do CharacterSheetSummaryService —
    # único local que consolida feats + raça + classe + equipamento. Antes
    # do fix da Fase 5, defaults_for usava DEX cru e AC=10 hardcoded, ignorando
    # Alerta (+5 init), Mestre de Armas Duplas (+1 CA), etc.
    #
    # Retorna `nil` quando o summary não pode ser construído — caller usa
    # caminho legado.
    def build_combat_defaults_from_summary(sheet)
      return nil unless sheet&.id

      cmd = CharacterSheetSummaryService.call(sheet_id: sheet.id, sync: false)
      return nil unless cmd&.success?

      summary = cmd.result
      scores = summary.dig(:abilities, :scores) || {}
      dex = (scores[:dex] || scores['dex']).to_i
      dex = 10 unless dex.positive?

      # Iniciativa = (DEX-10)/2 + soma de modifiers de feats sobre 'initiative'
      # (FeatProducer.alerta_initiative_bonus, etc.).
      base_ini = ((dex - 10) / 2.0).floor
      feat_ini = (summary.dig(:modifiers, :initiative_bonus) ||
                  summary.dig(:modifiers, :feat_initiative_bonus) || 0).to_i

      # AC vive em summary[:equipment][:ac][:ac] (estrutura do
      # CharacterSheetSummaryService, agregando armadura + feats + estilo de
      # luta + itens mágicos). Fallback 10 (nu, sem AC).
      ac = (summary.dig(:equipment, :ac, :ac) || 10).to_i
      ac = 10 if ac < 1

      {
        hp_current: sheet.hp_current.to_i,
        hp_max:     sheet.hp_max.to_i,
        ac:         ac,
        initiative_bonus: base_ini + feat_ini,
        tie_break_dex: dex,
      }
    rescue StandardError
      nil
    end

    def character_dex_score(sheet)
      return 10 unless sheet

      meta = sheet.metadata
      meta = meta.to_unsafe_h if meta.is_a?(ActionController::Parameters)
      meta = meta.deep_symbolize_keys if meta.is_a?(Hash)

      raw = meta&.dig(:abilities, :scores, :dex) || meta&.dig('abilities', 'scores', 'dex')
      dex = raw.to_i
      dex.positive? ? dex : 10
    end

    def parse_initiative_param(raw)
      return nil if raw.nil?
      return nil if raw == ''

      raw.to_i
    end

    # Campos de ESTADO DE TURNO que o DONO do PC pode mutar no próprio
    # combatente. São válvulas controladas pelo front (gasto de ação/bônus/
    # movimento/reação e estado opaco de turno). NÃO inclui campos sensíveis
    # (hp, ac, temp_hp, conditions, death_saves, is_dead, ...) — esses
    # continuam exclusivos do DM.
    PLAYER_TURN_STATE_FIELDS = %w[actions_used turn_state].freeze

    # Campos de EFEITO DE COMBATE (dano/cura + transição de morte derivada) que o
    # JOGADOR DO TURNO ATUAL pode aplicar em QUALQUER combatente — habilita
    # poção/ataque/magia do jogador. A regra "curado de 0 volta à batalha" exige
    # a transição completa (hp + condições + death saves + estabilizado + morto),
    # toda derivada no front por `deriveHpTransition`. Escopo: só no turno do
    # próprio PC e combate ativo; auditável pelo log de combate.
    COMBAT_EFFECT_FIELDS = %w[
      hp_current hp_max temp_hp conditions death_saves is_stabilized is_dead
      is_concentrating concentration_spell
    ].freeze

    # Efeitos que o jogador do TURNO ATUAL (conjurante) pode aplicar em QUALQUER
    # combatente, inclusive alvos inimigos/NPC do Mestre: os campos de combate acima
    # + `turn_state`. O `turn_state` carrega os efeitos da magia sobre o alvo — em
    # especial o `pendingTargetSave` (prompt de TR de uma magia de AREA). Sem ele, um
    # AoE conjurado por JOGADOR nao conseguia registrar o TR nos alvos do Mestre (o
    # write batia em 403). NAO inclui `actions_used`: a economia de acao do alvo e
    # dele, o conjurante nunca a gasta. Escopo seguro: so no PROPRIO turno do jogador
    # (current_turn_belongs_to_user?), com o DM sempre autoritativo por cima.
    COMBAT_EFFECT_ON_TURN_FIELDS = (COMBAT_EFFECT_FIELDS + %w[turn_state]).freeze

    # Campos que o dono muda SÓ no PRÓPRIO combatente — nunca no alheio, nem no
    # próprio turno. A CA de uma forma conduzida pelo cliente dele: a Fúria com a
    # Forma de Urso grava a CA nova no MESMO patch da ação bônus e do contador da
    # Fúria, e sem esta liberação o pacote inteiro dava 403 (sessão 90, 14/09).
    OWN_COMBATANT_ONLY_FIELDS = %w[ac].freeze

    # Autz do turn_state granular: MESMA politica do `update`, so que o endpoint
    # escreve EXCLUSIVAMENTE `turn_state` (nunca hp/condicoes/iniciativa), entao o
    # escopo e estritamente mais estreito que o do PATCH que ele substitui.
    # DM sempre; o dono do combatente em qualquer turno (resolver o proprio TR
    # fora do turno); o ator do turno atual (impor pending a um alvo); e o reator
    # de AO/Retaliacao (escreve no alvo da reacao).
    def authorize_turn_state_ops!
      return if site_or_table_dm?
      return if player_owns_combatant?
      return if current_turn_belongs_to_user?
      return if reactor_targeting_this_combatant?

      render json: { error: 'sem permissao para mutar o turn_state deste combatente' }, status: :forbidden
    end

    # A iniciativa pelo servidor: o DM sempre; o dono do combatente (a recusa da segunda rolagem fica na action, sob
    # o lock).
    def authorize_roll_initiative!
      return if site_or_table_dm?
      return if player_owns_combatant?

      render json: { error: 'apenas o DM ou o dono do combatente rola esta iniciativa' }, status: :forbidden
    end

    def authorize_combatant_update!
      return if site_or_table_dm?
      return if player_setting_own_initiative_only?
      return if player_updating_own_turn_state?
      return if player_applying_combat_effect_on_own_turn?
      return if player_updating_own_combatant?
      return if player_applying_reaction_damage?

      render json: { error: 'apenas o DM da mesa ou o mestre da plataforma pode mutar combatentes' }, status: :forbidden
    end

    # Autz do apply_typed_damage: DM SEMPRE; o ATACANTE do turno atual aplica dano
    # em QUALQUER alvo (espelha player_applying_combat_effect_on_own_turn?, sem a
    # allowlist de params — este endpoint só aplica dano tipado via serviço, nunca
    # escreve campos arbitrários); o REATOR de AO aplica no alvo da reação.
    def authorize_apply_typed_damage!
      return if site_or_table_dm?
      return if current_turn_belongs_to_user?
      return if reactor_targeting_this_combatant?

      trace_apply_typed_damage(stage: 'command_rejected', outcome: 'rejected', error_class: 'authorization_failed')
      render json: { error: 'apenas o DM, o atacante do turno atual ou o reator de uma reação pode aplicar dano' }, status: :forbidden
    end

    def trace_apply_typed_damage_received!
      @typed_damage_trace_started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @typed_damage_trace = Realtime::Telemetry.request_context(request)
      trace_apply_typed_damage(stage: 'command_received', outcome: 'pending')
    end

    def typed_damage_trace
      @typed_damage_trace ||= Realtime::Telemetry.request_context(request)
    end

    def trace_apply_typed_damage(stage:, outcome:, event_id: nil, error_class: nil)
      started_at = @typed_damage_trace_started_at || Process.clock_gettime(Process::CLOCK_MONOTONIC)
      Realtime::Telemetry.emit(
        stage: stage,
        domain: 'combat',
        event_type: 'typed_damage',
        event_id: event_id,
        command_id: typed_damage_trace[:command_id],
        client_id: typed_damage_trace[:client_id],
        aggregate_type: 'combatant',
        aggregate_id: @combatant&.id,
        actor_id: @current_user&.id,
        duration_ms: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000.0,
        outcome: outcome,
        error_class: error_class,
      )
    end

    # Variante de player_applying_reaction_damage? SEM depender de combatant_update_params
    # (o apply_typed_damage não recebe `combatant`): o PC do jogador é o REATOR
    # (source_id) de uma interação `opportunity_attack` ATIVA e ESTE combatente é o alvo.
    def reactor_targeting_this_combatant?
      ai = @combatant.combat_state&.active_interaction
      return false unless ai.is_a?(Hash) && ai['kind'] == 'opportunity_attack'

      reactor_char_id = ai['source_id'].to_s
      return false if reactor_char_id.blank?
      return false unless @current_user.characters.exists?(id: reactor_char_id)

      mover_combatant_id = ai.dig('opportunity_attack', 'mover_combatant_id').to_s
      target_ids = Array(ai['target_ids']).map(&:to_s)
      (mover_combatant_id.present? && mover_combatant_id == @combatant.id.to_s) ||
        target_ids.include?(@combatant.combatable_id.to_s)
    end

    # Parcelas do ataque: [{ amount:, damage_type?, magical? }]. Permite cada
    # parcela (ActionController::Parameters) e devolve hashes limpos p/ o serviço.
    def apply_typed_damage_parcels
      Array(params[:parcels]).map do |p|
        pp = p.respond_to?(:permit) ? p.permit(:amount, :damage_type, :magical) : p
        { amount: pp[:amount], damage_type: pp[:damage_type], magical: pp[:magical] }
      end
    end

    def broadcast_save_prompt_resolved(save, roll_group_id, trace)
      rg = roll_group_id.to_s.presence
      return unless rg

      ActionCable.server.broadcast(
        SessionFeedChannel.stream_name_for(@schedule.id),
        {
          'kind' => 'save_prompt_resolved',
          'id' => "spr-server-#{SecureRandom.uuid}",
          'timestamp' => (Time.current.to_f * 1000).to_i,
          'sessionId' => @schedule.id.to_s,
          'rollGroupId' => rg,
          'clientId' => trace[:client_id],
          'commandId' => trace[:command_id],
          'save' => save,
        }.compact,
      )
    end

    # O REATOR de uma reacao (ex.: Ataque de Oportunidade) aplica dano no ALVO da reacao —
    # um combatente que NAO e dele e FORA do seu turno. E legitimo: existe uma interacao
    # ATIVA `opportunity_attack` no combate onde o PC do jogador e o REATOR (`source_id`) e
    # este combatente e o ALVO (mover). Escopo SEGURO: so campos de EFEITO DE COMBATE
    # + `turn_state` (MESMA allowlist do atacante no proprio turno,
    # COMBAT_EFFECT_ON_TURN_FIELDS — sem `actions_used`), e so enquanto a interacao existe.
    # ⚠️ `turn_state` E OBRIGATORIO na allowlist: o caminho de dano do front SEMPRE anexa
    # `turn_state.rageTookDamageSinceLastTurn` ao sofrer dano (GameSessionPage handleUpdateCombatant)
    # — sem ele o payload REAL do AO (hp_current+temp_hp+turn_state) caia fora da lista e dava
    # 403, e o AO do JOGADOR nao subtraia HP (o dano so passava se, por acaso, viesse hp puro).
    # DM autoritativo por cima; auditavel pelo log de combate.
    def player_applying_reaction_damage?
      ai = @combatant.combat_state&.active_interaction
      return false unless ai.is_a?(Hash) && ai['kind'] == 'opportunity_attack'

      reactor_char_id = ai['source_id'].to_s
      return false if reactor_char_id.blank?
      return false unless @current_user.characters.exists?(id: reactor_char_id)

      # Este combatente e o ALVO (mover) da interacao?
      mover_combatant_id = ai.dig('opportunity_attack', 'mover_combatant_id').to_s
      target_ids = Array(ai['target_ids']).map(&:to_s)
      is_target = (mover_combatant_id.present? && mover_combatant_id == @combatant.id.to_s) ||
                  target_ids.include?(@combatant.combatable_id.to_s)
      return false unless is_target

      keys = combatant_update_params.to_h.keys.map(&:to_s)
      return false if keys.empty?

      (keys - COMBAT_EFFECT_ON_TURN_FIELDS).empty?
    end

    # Teste de morte: DM sempre; jogador só grava o teste do PRÓPRIO combatente
    # (PC dele) e só quando é o turno desse combatente. Espelha o padrão de
    # efeitos de combate no próprio turno. NPC fica exclusivamente com o DM.
    # Gastar o dado e decisao de QUEM O CARREGA: o DM da mesa, ou o dono do PC
    # portador. Sem esta checagem o endpoint ficaria aberto a qualquer usuario
    # autenticado (o `authorize_write!` foi dispensado para o dono poder gastar).
    def authorize_consume_bardic_inspiration!
      return if site_or_table_dm?
      return if @combatant&.combatable_type == 'Character' &&
                @combatant.combatable&.user_id == @current_user&.id

      render json: { error: 'apenas o DM ou o dono do personagem pode gastar a Inspiração Bárdica' },
             status: :forbidden
    end

    def authorize_record_death_save!
      return if site_or_table_dm?
      # Jogador só grava o teste de morte do PRÓPRIO combatente, e só quando é o turno dele.
      return if current_turn_belongs_to_user? && current_turn_combatant&.id == @combatant&.id

      render json: { error: 'apenas o DM ou o dono do PC no próprio turno pode gravar teste de morte' }, status: :forbidden
    end

    # Jogador cujo combatente e o do TURNO ATUAL (conjurante) pode aplicar efeitos de
    # combate em QUALQUER combatente, inclusive alvos NPC do Mestre: dano/cura/condicoes
    # + `turn_state` (ex.: registrar o `pendingTargetSave`/TR de uma magia de AREA nos
    # alvos). Conservador: valida a lista EXATA de chaves contra COMBAT_EFFECT_ON_TURN_FIELDS
    # (nada fora passa) — `actions_used` fica DE FORA (economia do alvo e dele).
    def player_applying_combat_effect_on_own_turn?
      return false unless current_turn_belongs_to_user?

      p = combatant_update_params.to_h
      keys = p.keys.map(&:to_s)
      return false if keys.empty?

      (keys - COMBAT_EFFECT_ON_TURN_FIELDS).empty?
    end

    # Jogador só pode definir iniciativa no próprio PC, uma vez (de nil → valor).
    def player_setting_own_initiative_only?
      return false unless player_owns_combatant?
      return false unless @combatant.initiative.nil?

      p = combatant_update_params.to_h
      keys = p.keys.map(&:to_s).sort
      return false unless keys == ['initiative']

      p.key?('initiative') && !p['initiative'].nil?
    end

    # Dono do PC pode atualizar APENAS os campos de estado de turno do próprio
    # combatente (allowlist em PLAYER_TURN_STATE_FIELDS). Qualquer chave fora
    # da allowlist (hp, ac, conditions, is_dead, etc.) cai fora e o jogador
    # recebe 403 — só o DM toca nesses. Conservador por design: validamos a
    # lista EXATA de chaves enviadas, não apenas a presença das permitidas.
    def player_updating_own_turn_state?
      return false unless player_owns_combatant?

      p = combatant_update_params.to_h
      keys = p.keys.map(&:to_s)
      return false if keys.empty?

      (keys - PLAYER_TURN_STATE_FIELDS).empty?
    end

    # O JOGADOR pode mutar o SEU PRÓPRIO combatente com campos de EFEITO DE COMBATE
    # + turn_state em QUALQUER turno (não só no dele). Habilita o jogador a resolver
    # o PRÓPRIO teste de resistência quando é ALVO fora do seu turno (ex.: apanha uma
    # área na vez de outro): a resolução mexe no `hp` dele (auto-dano) e no turn_state
    # (limpa o pending), o que não cabia em `player_updating_own_turn_state?` (só
    # turn_state) nem em `player_applying_combat_effect_on_own_turn?` (exige o turno
    # ser dele). Escopo SEGURO: só o próprio combatente (`player_owns_combatant?`) e
    # só campos de combate/turn_state/CA (allowlist) — nunca outro combatente. Auditável
    # pelo log de combate. Sem esta regra, rolar o próprio TR fora do turno dava 403 e
    # o pending nunca resolvia (reload destravava; conjurador preso).
    def player_updating_own_combatant?
      return false unless player_owns_combatant?

      keys = combatant_update_params.to_h.keys.map(&:to_s)
      return false if keys.empty?

      (keys - (COMBAT_EFFECT_FIELDS + PLAYER_TURN_STATE_FIELDS + OWN_COMBATANT_ONLY_FIELDS)).empty?
    end

    # O combatente pertence ao usuário autenticado: ou é o PC dele, ou é um
    # ALIADO INVOCADO por um PC dele (familiar do Pacto da Corrente, morto-vivo
    # do patrono da Morte).
    #
    # ⚠️ O invocado precisa entrar aqui, e não só na allowlist de efeito, porque
    # o jogador tem de mexer na ECONOMIA DE AÇÃO dele — a Investida do Familiar
    # é literalmente "o familiar ataca com a REAÇÃO dele". Efeito-em-alheio não
    # cobre `actions_used`, de propósito.
    def player_owns_combatant?
      case @combatant.combatable_type
      when Character.name
        @combatant.combatable&.user_id == @current_user.id
      when CombatNpc.name
        npc = @combatant.combatable
        npc&.owner_character_id.present? && npc.owner_user_id == @current_user.id
      else
        false
      end
    end
  end
end
