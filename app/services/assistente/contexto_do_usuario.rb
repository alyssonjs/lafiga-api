# frozen_string_literal: true

module Assistente
  # O CONTEXTO DO USUÁRIO para o ZaraGod (03/12/2026, a A1): os personagens DELE, o diário dos personagens dele, as
  # anotações das campanhas que ele VÊ (`CampaignNote.visible_to`) e o resumo das últimas sessões dos grupos dele.
  #
  # - Só o que o próprio usuário já vê no site. Nunca as `dm_notes` (do personagem ou da sessão): são do mestre.
  # - Cada texto é cortado (`CORTE`) e o total também (`TOTAL_MAXIMO`): o custo da chamada fica previsível.
  #
  #   Assistente::ContextoDoUsuario.call(user) # => String (Markdown)
  class ContextoDoUsuario
    PERSONAGENS = 10
    DIARIO = 12
    NOTAS = 25
    SESSOES = 6
    CORTE = 600
    TOTAL_MAXIMO = 40_000

    def self.call(user)
      new(user).call
    end

    def initialize(user)
      @user = user
    end

    def call
      partes = [
        "## CONTEXTO DO USUÁRIO\n\nUsuário: #{@user.username.presence || "id #{@user.id}"}#{mestre? ? ' (é MESTRE)' : ''}.",
        secao('Campanhas (grupos) dele', campanhas),
        secao('Personagens dele', personagens),
        secao('Diário dos personagens dele (o mais novo primeiro)', diario),
        secao('Anotações das campanhas que ele vê (o diário da campanha; o mais novo primeiro)', notas),
        secao("Próximas sessões que ele vê (hoje é #{Date.current.strftime('%d/%m/%Y')}; a mais perto primeiro)", proximas),
        secao('Últimas sessões dos grupos dele', sessoes)
      ]
      partes.compact.join("\n\n").first(TOTAL_MAXIMO)
    end

    private

    def mestre?
      Group.user_is_dm?(@user)
    end

    def secao(titulo, linhas)
      return "### #{titulo}\n(nenhum)" if linhas.empty?

      "### #{titulo}\n#{linhas.join("\n")}"
    end

    def personagens
      @user.characters
           .includes(:group, sheet: [:race, :sub_race, :alignment, :background, :feats, { sheet_klasses: %i[klass sub_klass] }])
           .order(updated_at: :desc).limit(PERSONAGENS).map { |c| linha_do_personagem(c) }
    end

    def linha_do_personagem(personagem)
      ficha = personagem.sheet
      cabeca = "- #{personagem.name.presence || 'Sem nome'} (id #{personagem.id}#{personagem.draft? ? ', rascunho' : ''}" \
               "#{personagem.group ? ", grupo #{personagem.group.name}" : ''})"
      return cabeca unless ficha

      classes = ficha.sheet_klasses.map do |sk|
        [sk.klass&.name, sk.sub_klass&.name ? "(#{sk.sub_klass.name})" : nil, sk.level].compact.join(' ')
      end
      atributos = %i[str dex con int wis cha].map { |a| "#{a.upcase} #{ficha.public_send(a)}" }.join(', ')
      [
        cabeca,
        "  Raça: #{[ficha.race&.name, ficha.sub_race&.name].compact.join(' / ')}. " \
        "Classes: #{classes.presence&.join(' + ') || '—'}. Nível total #{ficha.current_level}.",
        "  PV #{ficha.hp_current}/#{ficha.hp_max}#{ficha.temp_hp.to_i.positive? ? " (+#{ficha.temp_hp} temp.)" : ''}. " \
        "XP #{ficha.experience_points}. #{atributos}.",
        "  Antecedente: #{ficha.background&.name || '—'}. Alinhamento: #{ficha.alignment&.name || '—'}. " \
        "Talentos: #{ficha.feats.map(&:name).presence&.join(', ') || '—'}.",
        (personagem.background.present? ? "  História: #{corta(personagem.background)}" : nil)
      ].compact.join("\n")
    end

    def diario
      DiaryEntry.joins(:character).where(characters: { user_id: @user.id })
                .includes(:character, :schedule).recent_first.limit(DIARIO).map do |e|
        sessao = e.schedule ? ", sessão #{e.schedule.title} (id #{e.schedule_id})" : ''
        "- [#{e.character.name}, #{data(e.updated_at)}#{sessao}] #{e.title.presence || 'Sem título'}: #{corta(e.content)}"
      end
    end

    def grupos
      @grupos ||= Group.where(id: @user.characters.select(:group_id)).or(Group.where(dm_user_id: @user.id))
    end

    # Os grupos com o id, para o ZaraGod ler e anotar UM grupo por vez.
    def campanhas
      onde_anota = DadosDoUsuario.new(@user).grupos_onde_anota.where(id: grupos.select(:id)).pluck(:id)
      grupos.order(:name).map do |g|
        "- #{g.name} (grupo id #{g.id})#{g.dm_user_id == @user.id ? ', ele é o mestre do grupo' : ''}" \
          "#{onde_anota.include?(g.id) ? ', pode anotar' : ', só lê'}"
      end
    end

    def notas
      CampaignNote.where(group_id: grupos.select(:id)).visible_to(@user)
                  .includes(:group, :user, :schedule).recent_first.limit(NOTAS).map do |n|
        sessao = n.schedule ? ", sessão #{n.schedule.title} (id #{n.schedule_id})" : ''
        privada = n.visibility_dm_only? ? ', só do mestre' : ''
        "- [#{n.group.name}, #{n.kind}, por #{n.user&.username}, #{data(n.updated_at)}#{sessao}#{privada}] " \
          "#{n.title.presence || 'Sem título'}: #{corta(n.body)}"
      end
    end

    # As mesmas do calendário dele (`DadosDoUsuario`, pela permissão); o resto o ZaraGod busca pela ferramenta.
    def proximas
      DadosDoUsuario.new(@user).proximas_sessoes.map { |s| DadosDoUsuario.linha_da_sessao(s) }
    end

    def sessoes
      Schedule.where(group_id: grupos.select(:id)).order(created_at: :desc).limit(SESSOES).map do |s|
        resumo = s.summary.presence || s.description.presence
        "- #{s.title} (id #{s.id}, #{data(s.started_at || s.created_at)})#{resumo ? ": #{corta(resumo)}" : ''}"
      end
    end

    def corta(texto)
      limpo = ActionController::Base.helpers.strip_tags(texto.to_s).gsub(/\s+/, ' ').strip
      limpo.length > CORTE ? "#{limpo.first(CORTE)}…" : limpo
    end

    def data(momento)
      momento&.strftime('%d/%m/%Y')
    end
  end
end
