# frozen_string_literal: true

module Combat
  # A CONJURAÇÃO RESOLVIDA NO SERVIDOR (doc 56, Fase 1): a mesa manda só a intenção (a magia, o espaço, os alvos, a
  # escolha); o servidor monta o retrato pelo banco (`Regras::FichaDoCombatente`), sorteia a semente, roda o núcleo das
  # regras (`Regras::Magias`, o mesmo TS do jogo) e APLICA os eventos pelos caminhos que já existem:
  #
  # - `dano` → `TypedDamageService` com o dano antes da defesa (a mitigação e o PV temporário seguem as regras do
  #   servidor; morte e TR de morte também);
  # - os status do núcleo → `turn_state['nucleoStatus']` (via `apply_turn_state_ops!`, sob lock e com revisão);
  # - a concentração → `is_concentrating` / `concentration_spell` (+ `concentration_broken` quando cai);
  #
  # O ESPAÇO (Fase 2) sai AQUI, na mesma transação: o PC com ficha gasta o espaço do círculo pelo `CastSpellService`
  # (`runtime.spell_slots_used`), ou o do pacto (`pact: true`, a chave 'pact' do Bruxo). O cliente não paga mais o
  # espaço destas magias; `spend_slot: false` mantém o jeito da Fase 1 (o cliente paga). O NPC não tem espaço no tracker.
  #
  # As zonas (Raio Lunar) e as superfícies voltam nos eventos: a mesa ainda não guarda zona no servidor (doc 56, §6).
  # Devolve os eventos, a semente e quantos dados saíram (a resolução é refeita pela semente, para auditoria).
  class ResolveSpellService
    prepend SimpleCommand

    # um serviço de aplicação recusou no meio: a transação volta inteira
    class Falha < StandardError; end

    def initialize(combat_state:, caster:, spell:, slot_level:, target_ids: [], choice: nil, point: nil, interruption: nil,
                   current_user: nil, seed: SecureRandom.random_number(2**31), spend_slot: true, pact: false)
      @combat_state = combat_state
      @caster       = caster
      @spell        = spell.to_s
      @slot_level   = slot_level.to_i
      @target_ids   = Array(target_ids).map(&:to_s).uniq
      @choice       = choice.presence
      @point        = point
      @interruption = interruption
      @current_user = current_user
      @seed         = seed.to_i
      @spend_slot   = spend_slot
      @pact         = pact
    end

    def call
      return errors.add(:spell, "fora do núcleo das regras: #{@spell}") && nil unless Regras::Magias.magias.include?(@spell)

      combatentes = @combat_state.combat_combatants.includes(:combatable).to_a
      alvos = @target_ids.map { |id| combatentes.find { |c| c.id.to_s == id } }
      return errors.add(:target_ids, 'alvo fora do combate') && nil if alvos.any?(&:nil?)

      completos = ([@caster] + alvos).map(&:id)
      saida = Regras::Magias.conjura(entrada(combatentes, alvos, completos))
      recusa = Array(saida['eventos']).find { |e| e['tipo'] == 'recusa' }
      return errors.add(:base, recusa['motivo']) && nil if recusa

      tocados = aplica!(saida, combatentes)
      {
        spell: @spell,
        events: saida['eventos'],
        seed: @seed,
        dice_used: saida.dig('dados', 'usados').to_i,
        combatants: tocados,
        runtime: @runtime&.as_payload,
      }.compact
    rescue Falha => e
      errors.add(:base, e.message)
      nil
    rescue Regras::Magias::Erro => e
      raise if e.is_a?(Regras::Magias::Indisponivel)

      errors.add(:base, e.message)
      nil
    end

    private

    def entrada(combatentes, alvos, completos)
      cena = combatentes.reject { |c| completos.include?(c.id) }
      {
        'modo' => 'conjurar', 'magia' => @spell, 'circulo' => @slot_level, 'escolha' => @choice,
        'ponto' => ponto, 'interrupcao' => interrupcao, 'rodada' => @combat_state.round.to_i,
        'conjurador' => Regras::FichaDoCombatente.de(@caster),
        'alvos' => alvos.map { |c| Regras::FichaDoCombatente.de(c) },
        'cena' => cena.map { |c| Regras::FichaDoCombatente.de(c, completa: false) },
        'dados' => { 'semente' => @seed, 'inicio' => 0 },
      }.compact
    end

    def ponto
      return nil unless @point.respond_to?(:[]) && !@point[:x].nil? && !@point[:y].nil?

      { 'x' => @point[:x].to_f, 'y' => @point[:y].to_f }
    end

    # o Escudo: o ataque que disparou a reação (o total e o d20 natural)
    def interrupcao
      a = @interruption.respond_to?(:[]) ? @interruption[:attack] : nil
      return nil unless a.respond_to?(:[]) && !a[:total].nil?

      { 'ataque' => { 'total' => a[:total].to_i, 'natural' => a[:natural].presence&.to_i, 'atacante' => a[:attacker].presence&.to_s }.compact }
    end

    def aplica!(saida, combatentes)
      por_id = combatentes.index_by { |c| c.id.to_s }
      tocados = {}
      eventos = Array(saida['eventos'])
      nome = eventos.find { |e| e['tipo'] == 'conjuracao' }&.dig('nome') || @spell

      ActiveRecord::Base.transaction do
        eventos.each do |e|
          case e['tipo']
          when 'dano'
            c = por_id[e['alvo'].to_s]
            next unless c && e['mitigacao'] != 'imune_a_magia' && e['antesDaDefesa'].to_i.positive?

            r = ::Combat::TypedDamageService.call(combatant: c, current_user: @current_user,
                                                  parcels: [{ amount: e['antesDaDefesa'].to_i, damage_type: e['tipoDeDano'], magical: true }])
            raise Falha, r.errors.full_messages.to_sentence unless r.success?

            tocados[c.id] = c
          when 'cura'
            # doc 56 §11 (lote B): a cura do núcleo (o rolado + o mod., até o PV máximo) pelo mesmo `heal!` da rota de cura
            c = por_id[e['alvo'].to_s]
            next unless c && e['quantia'].to_i.positive?

            c.with_lock { c.heal!(e['quantia'].to_i) }
            tocados[c.id] = c
          # doc 56 §11 (lotes C a H): o PV temporário (fica o maior: o núcleo já fez a conta), o PV máximo (a Ajuda, o Ferir),
          # a condição tirada (as Restaurações) e o revivido. O movimento, a invocação e a forma não têm onde ficar no
          # servidor da mesa (sem posições nem fichas de invocação): o cliente os lê na resolução.
          when 'pv_temp'
            c = por_id[e['alvo'].to_s]
            next unless c

            c.update!(temp_hp: [e['pvTempDepois'].to_i, 0].max)
            tocados[c.id] = c
          when 'pv_max'
            c = por_id[e['alvo'].to_s]
            next unless c

            c.update!(hp_max: [e['pvMaxDepois'].to_i, 1].max, hp_current: [e['pvDepois'].to_i, 0].max)
            tocados[c.id] = c
          when 'condicao_removida'
            c = por_id[e['alvo'].to_s]
            next unless c

            alvo = e['condicao'].to_s.strip.downcase
            resto = Array(c.conditions).reject { |x| (x.is_a?(Hash) ? (x['id'] || x['name'] || x['key']) : x).to_s.strip.downcase == alvo }
            next if resto.size == Array(c.conditions).size

            c.update!(conditions: resto)
            tocados[c.id] = c
          when 'revivido'
            c = por_id[e['alvo'].to_s]
            next unless c

            c.update!(hp_current: [e['pv'].to_i, 1].max, is_dead: false, is_stabilized: false)
            tocados[c.id] = c
          when 'concentracao'
            c = por_id[e['conjurador'].to_s]
            next unless c

            if e['estado'] == 'inicio'
              c.update!(is_concentrating: true, concentration_spell: nome)
            else
              anterior = c.concentration_spell
              c.update!(is_concentrating: false, concentration_spell: nil)
              ::Combat::Broadcaster.concentration_broken(c, spell_name: anterior)
            end
            tocados[c.id] = c
          end
        end

        @runtime = gasta_o_espaco!(eventos)

        # os status: a lista final de cada ficha (o `estadoNovo` do núcleo) onde ela mudou
        Array(saida.dig('estadoNovo', 'fichas')).each do |f|
          c = por_id[f['id'].to_s]
          next unless c

          novos = Array(f['status'])
          next if novos == Regras::FichaDoCombatente.status(c)

          c.apply_turn_state_ops!([{ 'op' => 'set', 'key' => Regras::FichaDoCombatente::CHAVE_DOS_STATUS, 'value' => novos }])
          tocados[c.id] = c
        end
      end

      tocados.values.each { |c| c.reload }
    end

    # o espaço do círculo que a conjuração custou (o `custo.espaco` do evento `conjuracao`), na ficha do PC conjurador
    def gasta_o_espaco!(eventos)
      conj = eventos.find { |e| e['tipo'] == 'conjuracao' }
      return nil unless @spend_slot && conj && conj['circulo'].to_i.positive? && conj.dig('custo', 'espaco').to_i.positive?
      return nil unless @caster.combatable_type == 'Character'

      sheet = @caster.combatable&.sheet
      return nil unless sheet
      return gasta_o_pacto!(sheet) if @pact

      r = ::Combat::CastSpellService.call(sheet: sheet, slot_level: conj['circulo'].to_i, spell_name: conj['nome'])
      raise Falha, r.errors.full_messages.to_sentence unless r.success?

      r.result[:runtime]
    end

    def gasta_o_pacto!(sheet)
      runtime = sheet.runtime!
      usados = Hash(runtime.spell_slots_used)['pact'].to_i
      runtime.apply_patch!('spell_slots_used' => { 'pact' => usados + 1 })
      runtime
    end
  end
end
