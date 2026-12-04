# frozen_string_literal: true

module Assistente
  # A AGENDA do ZaraGod no chat (03/12/2026): marcar, remarcar e cancelar a sessão e sugerir datas, pelas MESMAS
  # regras do `player/schedules`:
  #
  # - Marca quem pode criar no grupo: DM/Admin em qualquer um; o jogador só nos grupos onde tem personagem
  #   (`user.groups`, o `create` do controller). A sessão nasce `waiting` pelo `ScheduleService` (data não passada,
  #   dia não vetado, os personagens do grupo anexados, a continuidade copiada) e avisa a mesa (`SessionPushJob`).
  # - Um grupo tem UMA sessão de campanha aberta (reserved/waiting/in_progress): com uma aberta, marcar é recusado e o
  #   caminho é remarcar. Um usuário não cria duas sessões abertas no mesmo dia (as validações do `Schedule`).
  # - Cancela quem o `Schedule#cancellable_by?` deixa (DM/Admin ou o jogador com personagem anexado à sessão). A sessão
  #   em andamento não se cancela nem se remarca pelo chat: isso fica na tela da mesa.
  # - Remarcar = cancelar a sessão aberta do grupo do personagem e marcar a nova, numa transação só.
  # - O MODELO NÃO GRAVA: `marca_sessao`, `remarca_sessao` e `cancela_sessao` validam tudo e devolvem uma PROPOSTA; o
  #   chat mostra o botão "Confirmar" e só o clique (POST /api/v1/assistente/confirmar → `#confirma`) grava, revalidando
  #   tudo de novo. Assim nenhum texto injetado (numa nota, num resumo, numa fala forjada) muda a agenda sozinho.
  class AgendaDoUsuario
    DIAS = %w[domingo segunda terça quarta quinta sexta sábado].freeze
    QUAL_GRUPO = {
      personagem_id: { type: 'integer',
                       description: 'O personagem do usuário: a sessão é a do grupo dele (o jeito preferido).' },
      grupo_id: { type: 'integer', description: 'O grupo, quando não houver personagem (o mestre).' }
    }.freeze

    FERRAMENTAS = [
      {
        name: 'datas_livres',
        description: 'Sugere datas para a próxima sessão de um grupo: só dias de hoje em diante, sem dia vetado e ' \
                     'sem outra sessão do usuário no dia; primeiro o dia da semana e o horário em que o grupo ' \
                     'costuma jogar. Diz também se o grupo já tem sessão aberta. Use antes de marcar ou remarcar.',
        input_schema: {
          type: 'object',
          properties: QUAL_GRUPO.merge(
            a_partir_de: { type: 'string', description: 'AAAA-MM-DD; padrão hoje.' },
            dias: { type: 'integer', description: 'Quantos dias olhar para a frente (padrão 30, até 90).' },
            dias_da_semana: { type: 'array', items: { type: 'integer' },
                              description: 'Filtra os dias da semana (0 = domingo … 6 = sábado).' },
            quantidade: { type: 'integer', description: 'Quantas sugestões (padrão 5, até 10).' }
          )
        }
      },
      {
        name: 'marca_sessao',
        description: 'PROPÕE marcar uma sessão de campanha para o grupo (o usuário confirma no botão do chat; nada ' \
                     'muda antes). Recusa se o grupo já tem sessão aberta (então é remarcar).',
        input_schema: {
          type: 'object',
          properties: QUAL_GRUPO.merge(
            data: { type: 'string', description: 'AAAA-MM-DD.' },
            horario: { type: 'string', description: 'HH:MM (opcional).' },
            titulo: { type: 'string' },
            descricao: { type: 'string' }
          ),
          required: %w[data]
        }
      },
      {
        name: 'remarca_sessao',
        description: 'PROPÕE remarcar a sessão aberta do grupo do personagem: cancela a atual e marca a nova data ' \
                     'com o mesmo título, descrição e personagens (horário novo opcional). O usuário confirma no ' \
                     'botão do chat.',
        input_schema: {
          type: 'object',
          properties: QUAL_GRUPO.merge(
            data: { type: 'string', description: 'A nova data, AAAA-MM-DD.' },
            horario: { type: 'string', description: 'HH:MM; padrão o da sessão atual.' },
            motivo: { type: 'string' }
          ),
          required: %w[data]
        }
      },
      {
        name: 'cancela_sessao',
        description: 'PROPÕE cancelar a sessão aberta do grupo do personagem (ou a de `sessao_id`). O usuário ' \
                     'confirma no botão do chat.',
        input_schema: {
          type: 'object',
          properties: QUAL_GRUPO.merge(
            sessao_id: { type: 'integer' },
            motivo: { type: 'string' }
          )
        }
      }
    ].freeze

    NOMES = FERRAMENTAS.map { |f| f[:name] }.freeze
    ACOES = %w[marca remarca cancela].freeze

    def initialize(user)
      @user = user
    end

    def executa(nome, entrada)
      case nome
      when 'datas_livres' then datas_livres(entrada)
      when 'marca_sessao' then propoe('marca', entrada)
      when 'remarca_sessao' then propoe('remarca', entrada)
      when 'cancela_sessao' then propoe('cancela', entrada)
      else erro!("Ferramenta desconhecida: #{nome}")
      end
    end

    # O clique no "Confirmar": a proposta volta como veio e tudo é validado de novo, agora gravando.
    def confirma(proposta)
      e = (proposta.respond_to?(:to_unsafe_h) ? proposta.to_unsafe_h : proposta.to_h).deep_stringify_keys
      acao = e.delete('acao').to_s
      erro!('Proposta inválida.') unless ACOES.include?(acao)

      send(acao, e, grava: true)
    end

    private

    def erro!(msg)
      raise DadosDoUsuario::NaoEncontrado, msg
    end

    def mestre?
      @mestre = Group.user_is_dm?(@user) if @mestre.nil?
      @mestre
    end

    def grupos_onde_marca
      mestre? ? Group.all : Group.where(id: @user.characters.select(:group_id))
    end

    # O grupo pelo personagem (o dele; o mestre, qualquer um), pelo id ou, se o jogador só tem um, esse.
    def grupo!(e)
      grupo =
        if e['personagem_id'].present?
          c = (mestre? ? Character.all : @user.characters).find_by(id: e['personagem_id'])
          erro!('Personagem não encontrado (ou não é seu).') unless c
          erro!("#{c.name} não está em nenhum grupo.") unless c.group
          c.group
        elsif e['grupo_id'].present?
          Group.find_by(id: e['grupo_id']) || erro!('Grupo não encontrado.')
        else
          meus = mestre? ? [] : grupos_onde_marca.to_a
          erro!("Diga o personagem ou o grupo. Grupos: #{lista(meus)}.") unless meus.size == 1
          meus.first
        end
      return grupo if grupos_onde_marca.exists?(id: grupo.id)

      erro!("Você só marca sessão nos grupos onde tem personagem. Os seus: #{lista(grupos_onde_marca.to_a)}.")
    end

    def lista(grupos)
      grupos.any? ? grupos.map { |g| "#{g.name} (id #{g.id})" }.join(', ') : 'nenhum'
    end

    def aberta_do_grupo(grupo)
      Schedule.blocking_new_schedule.where(group_id: grupo.id).includes(:date_dimension).first
    end

    CAMPOS = %w[personagem_id grupo_id sessao_id data horario titulo descricao motivo].freeze

    # Valida sem gravar e devolve a proposta (só os campos conhecidos) com o resumo que o botão mostra.
    def propoe(acao, e)
      limpa = e.slice(*CAMPOS).reject { |_, v| v.blank? }
      resumo = send(acao, limpa, grava: false)
      { proposta: limpa.merge('acao' => acao), resumo: resumo,
        aviso: 'Nada mudou ainda: o usuário confirma no botão "Confirmar" do chat.' }
    end

    def data!(texto)
      d = Date.iso8601(texto.to_s)
      erro!('Não dá para marcar em data passada.') if d < Date.current
      d
    rescue ArgumentError
      erro!('Data inválida: use AAAA-MM-DD.')
    end

    def horario!(texto)
      return nil if texto.blank?
      return texto.to_s.strip if texto.to_s.strip.match?(/\A([01]?\d|2[0-3]):[0-5]\d\z/)

      erro!('Horário inválido: use HH:MM.')
    end

    def em_json(s)
      { id: s.id, titulo: s.title, data: s.date_dimension&.date&.iso8601, horario: s.scheduled_time,
        status: s.status, grupo: s.group&.name }
    end

    # ---- sugestões ----

    def datas_livres(e)
      grupo = grupo!(e)
      inicio = e['a_partir_de'].present? ? data!(e['a_partir_de']) : Date.current
      fim = inicio + (e['dias'].presence || 30).to_i.clamp(1, 90).days
      quantas = (e['quantidade'].presence || 5).to_i.clamp(1, 10)
      semana = Array(e['dias_da_semana']).map(&:to_i) & (0..6).to_a

      historico = grupo.schedules.where.not(status: :cancelled).joins(:date_dimension)
                       .pluck('date_dimensions.date', :scheduled_time)
      dia_costume = moda(historico.map { |d, _| d.wday })
      hora_costume = moda(historico.map(&:last).reject(&:blank?))

      vetados = DateDimension.where(date: inicio..fim, available: false).pluck(:date).to_set
      meus = Schedule.blocking_new_schedule.where(created_by_user_id: @user.id).joins(:date_dimension)
                     .where(date_dimensions: { date: inicio..fim }).pluck('date_dimensions.date').to_set
      outros = Schedule.blocking_new_schedule.where.not(group_id: grupo.id).joins(:date_dimension, :group)
                       .where(date_dimensions: { date: inicio..fim })
                       .pluck('date_dimensions.date', 'groups.name')
                       .group_by(&:first).transform_values { |v| v.map(&:last) }

      livres = (inicio..fim).reject { |d| vetados.include?(d) || meus.include?(d) }
      livres = livres.select { |d| semana.include?(d.wday) } if semana.any?
      ordem = livres.sort_by { |d| [d.wday == dia_costume ? 0 : 1, outros.key?(d) ? 1 : 0, d] }

      aberta = aberta_do_grupo(grupo)
      {
        grupo: { id: grupo.id, nome: grupo.name },
        sessao_aberta: aberta && em_json(aberta),
        costume: { dia_da_semana: dia_costume && DIAS[dia_costume], horario: hora_costume },
        sugestoes: ordem.first(quantas).sort.map do |d|
          { data: d.iso8601, dia_da_semana: DIAS[d.wday], horario_sugerido: hora_costume,
            outras_mesas_no_dia: outros[d] }.compact
        end
      }
    end

    def moda(valores)
      valores.tally.max_by { |_, n| n }&.first
    end

    # ---- escritas ----

    def marca(e, grava:)
      grupo = grupo!(e)
      data = data!(e['data'])
      if (aberta = aberta_do_grupo(grupo))
        erro!("O grupo #{grupo.name} já tem sessão aberta: \"#{aberta.title}\" (id #{aberta.id}) em " \
              "#{aberta.date_dimension.date.strftime('%d/%m/%Y')}. Para mudar a data, remarque.")
      end

      horario = horario!(e['horario'])
      titulo = e['titulo'].presence || "#{grupo.name}: #{data.strftime('%d/%m')}"
      unless grava
        return "Marcar \"#{titulo}\" do grupo #{grupo.name} em #{quando(data, horario)}."
      end

      nova = cria!(grupo: grupo, data: data, horario: horario, titulo: titulo, descricao: e['descricao'])
      SessionPushJob.perform_later(nova.id, 'created', @user.id)
      { marcada: em_json(nova) }
    end

    def quando(data, horario)
      "#{DIAS[data.wday]}, #{data.strftime('%d/%m/%Y')}#{horario.present? ? " às #{horario}" : ''}"
    end

    def remarca(e, grava:)
      grupo = grupo!(e)
      data = data!(e['data'])
      atual = aberta_do_grupo(grupo) || erro!("O grupo #{grupo.name} não tem sessão aberta: é só marcar.")
      pode_mexer!(atual)
      horario = horario!(e['horario']) || atual.scheduled_time
      unless grava
        return "Cancelar \"#{atual.title}\" (#{quando(atual.date_dimension.date, atual.scheduled_time)}) e " \
               "remarcar para #{quando(data, horario)}."
      end

      nova = nil
      ActiveRecord::Base.transaction do
        atual.cancel!(reason: e['motivo'].presence || "Remarcada para #{data.strftime('%d/%m/%Y')}.")
        nova = cria!(grupo: grupo, data: data, horario: horario,
                     titulo: atual.title, descricao: atual.description, campanha: atual.campaign_name,
                     personagens: atual.schedule_characters.pluck(:character_id))
      end
      SessionPushJob.perform_later(atual.id, 'cancelled', @user.id)
      SessionPushJob.perform_later(nova.id, 'created', @user.id)
      { cancelada: em_json(atual.reload), marcada: em_json(nova) }
    end

    def cancela(e, grava:)
      alvo =
        if e['sessao_id'].present?
          Schedule.find_by(id: e['sessao_id']) || erro!('Sessão não encontrada.')
        else
          grupo = grupo!(e)
          aberta_do_grupo(grupo) || erro!("O grupo #{grupo.name} não tem sessão aberta.")
        end
      erro!('Essa sessão já foi cancelada.') if alvo.cancelled?
      erro!('Essa sessão já foi concluída.') if alvo.completed?
      pode_mexer!(alvo)
      unless grava
        return "Cancelar \"#{alvo.title}\" do grupo #{alvo.group&.name} " \
               "(#{quando(alvo.date_dimension.date, alvo.scheduled_time)})."
      end

      alvo.cancel!(reason: e['motivo'].presence)
      SessionPushJob.perform_later(alvo.id, 'cancelled', @user.id)
      { cancelada: em_json(alvo) }
    end

    def pode_mexer!(sessao)
      erro!('Você não pode cancelar esta sessão (só quem tem personagem nela, ou o mestre).') unless
        sessao.cancellable_by?(@user)
      erro!('A sessão já está em andamento: encerre ou cancele pela tela da mesa.') if sessao.in_progress?
    end

    def cria!(grupo:, data:, horario:, titulo:, descricao: nil, campanha: nil, personagens: nil)
      attrs = { group_id: grupo.id, title: titulo, date: data.iso8601, status: :waiting,
                scheduled_time: horario, description: descricao.presence, campaign_name: campanha.presence }
      attrs[:character_ids] = personagens if personagens.present?
      ScheduleService.new(attrs.compact, current_user: @user).call.result
    rescue ArgumentError => ex
      erro!(ex.message)
    rescue ActiveRecord::RecordInvalid => ex
      erro!(ex.record.errors.full_messages.to_sentence)
    rescue ActiveRecord::RecordNotUnique
      erro!('Já existe uma sessão aberta para este grupo ou para você nesse dia.')
    end
  end
end
