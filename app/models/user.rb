class User < ApplicationRecord
    # Campos que NUNCA devem aparecer em payloads de API. Usado pelos
    # controllers de auth/me/admin via `as_json(except: SENSITIVE_API_FIELDS)`.
    #
    # `password_digest`: hash bcrypt — vazava em /authenticate, /signup e /me
    # antes desta refatoração. Bcrypt resiste a brute force razoável, mas
    # expor o hash facilita ataques offline e quebra a expectativa básica
    # de "credenciais nunca saem do servidor".
    #
    # `password_changed_at` NÃO está aqui — é metadado público (front mostra
    # "última troca de senha em ..." na Profile page) e revelar a data não
    # introduz vetor.
    SENSITIVE_API_FIELDS = %i[password_digest].freeze

    has_secure_password

    validates :password, length: { minimum: 6 }, allow_nil: true
    validates :email, presence: true, uniqueness: true
    validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }
    validates :username, presence: true, uniqueness: true
    validates :role_id, presence: true

    has_many :characters
    has_many :groups, through: :characters
    # Grupos onde este usuário é o DM (criador/dono). Distinto de `:groups`,
    # que são grupos onde o usuário tem characters. O criador entra aqui quando
    # um mestre (papel site-wide DM/Admin) cria o grupo via API, mesmo sem
    # personagem vinculado ainda.
    has_many :owned_groups, class_name: 'Group', foreign_key: :dm_user_id, dependent: :nullify
    # os servidores do jogo de que a conta é dona (DD-138; vários desde 20/10) e os em que ela entrou pelo código
    has_many :servidores, foreign_key: :user_id, dependent: :destroy, inverse_of: :dono
    has_many :servidor_participantes, dependent: :destroy
    has_many :schedules, through: :groups
    has_many :sheets, through: :characters
    has_many :sheet_klasses, through: :sheets
    has_many :campaign_notes
    has_many :push_subscriptions, dependent: :destroy

    belongs_to :role

    # Papéis que podem REDIGIR o conteúdo editorial do site — a wiki e as
    # páginas institucionais (Quem Somos, O que é Lafiga, House Rules).
    #
    # `Editor` (07/10/2026) é o papel novo: redige texto e NADA mais. Não entra
    # em `Group.user_is_dm?`, então segue sem combate, sem NPCs, sem usuários,
    # sem catálogo e sem ficha alheia — ver `authorize_content_editor`.
    # DM e Admin entram por herança: quem manda na mesa também escreve.
    CONTENT_EDITOR_ROLES = %w[DM Admin Editor].freeze

    def may_edit_content?
      return false unless role

      CONTENT_EDITOR_ROLES.include?(role.name)
    end

    before_save :mark_password_changed_at, if: :will_save_change_to_password_digest?

    # DM: custom XP thresholds (levels 2–20) for progression UI; see DmProgressionSettingsMerge.
    # JSON shape: { "xp_thresholds" => { "2" => 300, "3" => 900, ... } }
    # Column added in db/migrate/20260422140000_add_progression_settings_to_users.rb

    # Preferências de UI persistidas (coluna `ui_preferences`, jsonb).
    # `combat_hotbar`: ativação, por DM, do novo hotbar de combate. Guard de
    # coluna evita NoMethodError se o deploy adiantar o código sem o schema.
    def self.supports_ui_preferences?
      column_names.include?('ui_preferences')
    end

    # @return [Boolean]
    def combat_hotbar_pref?
      return false unless self.class.supports_ui_preferences?

      ActiveModel::Type::Boolean.new.cast((ui_preferences || {})['combat_hotbar']) || false
    end

    # Grava só a chave `combat_hotbar`, preservando o resto do jsonb.
    # @param value [Boolean, String] aceita "true"/"false"/1/0 (params HTTP).
    def set_combat_hotbar_pref!(value)
      return false unless self.class.supports_ui_preferences?

      casted = ActiveModel::Type::Boolean.new.cast(value) || false
      merged = (ui_preferences || {}).merge('combat_hotbar' => casted)
      update!(ui_preferences: merged)
    end

    # Persiste, por sessão, os atalhos de fichas fixados pelo mestre.
    # Uma lista vazia remove a entrada da sessão para evitar acumular chaves
    # sem uso no JSONB da conta.
    def set_floating_sheet_pins_pref!(session_id, character_ids)
      return false unless self.class.supports_ui_preferences?

      normalized_session_id = session_id.to_s.strip
      raise ArgumentError, 'sessão inválida' unless normalized_session_id.match?(/\A[a-zA-Z0-9:._-]{1,100}\z/)

      normalized_character_ids = Array(character_ids)
                                 .map { |id| id.to_s.strip }
                                 .select { |id| id.match?(/\A[a-zA-Z0-9:._-]{1,100}\z/) }
                                 .uniq
                                 .first(100)
      preferences = (ui_preferences || {}).deep_dup
      pins_by_session = preferences.fetch('floating_sheet_pins_by_session', {}).to_h

      if normalized_character_ids.empty?
        pins_by_session.delete(normalized_session_id)
      else
        pins_by_session[normalized_session_id] = normalized_character_ids
      end

      preferences['floating_sheet_pins_by_session'] = pins_by_session
      update!(ui_preferences: preferences)
    end

    private

    def mark_password_changed_at
      self.password_changed_at = Time.current
    end
end
