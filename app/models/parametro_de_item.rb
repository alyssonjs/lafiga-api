# frozen_string_literal: true

# Um PARÂMETRO DE ITEM canônico (06/12/2026): um tipo de efeito de item mágico criado pela forja do ZaraGod quando os
# do motor (`EFEITOS_DO_MOTOR`) não bastam. A `chave` vira o `kind` do efeito e vale para as próximas criações. O
# motor de combate não o roda sozinho: o efeito leva `name` e `desc` e o mestre aplica. `campos` só usa as chaves que
# o cadastro de item mágico guarda (`CAMPOS`), para o item continuar editável na tela do compêndio.
class ParametroDeItem < ApplicationRecord
  self.table_name = 'parametros_de_item'

  belongs_to :user, optional: true

  # Os efeitos que o motor do site roda (`MagicItemRules`); a mesma lista do `Assistente::ValidaProposta`.
  EFEITOS_DO_MOTOR = %w[
    ac_bonus set_ac_base attack_bonus damage_bonus_flat damage_bonus_dice weapon_is_magical resistance
    damage_immunity damage_vulnerability condition_immunity save_advantage skill_advantage ability_bonus ability_set
    set_ability speed_bonus passive_feature ignore_difficult_terrain apply_condition target_vulnerability
    damage_type_override damage_dice_override heal temp_hp scroll_spell item_spell
  ].freeze

  # As chaves de um efeito que o `MagicItemsController` aceita (`MAGIC_ITEM_EFFECTS_PERMIT`).
  CAMPOS = %w[
    value type note dice flat damage_type applies_to ability name desc source spell_name spell_api_index spell_level
    save_dc charge_cost damage_types conditions abilities skills
  ].freeze

  validates :chave, presence: true, uniqueness: true, format: { with: /\A[a-z][a-z0-9_]{2,40}\z/ }
  validates :nome, presence: true, length: { maximum: 80 }
  validates :descricao, presence: true, length: { minimum: 20, maximum: 1_000 }
  validate :chave_fora_do_motor
  validate :campos_conhecidos

  before_validation do
    self.chave = chave.to_s.strip.downcase.tr(' -', '__')
    self.campos = Array(campos).map(&:to_s).uniq
  end

  def self.efeito_conhecido?(kind)
    EFEITOS_DO_MOTOR.include?(kind.to_s) || where(chave: kind.to_s).exists?
  end

  def self.kinds_conhecidos
    EFEITOS_DO_MOTOR + order(:chave).pluck(:chave)
  end

  def resumo
    { chave: chave, nome: nome, descricao: descricao, campos: campos, exemplo: exemplo }
  end

  private

  def chave_fora_do_motor
    errors.add(:chave, 'já é um efeito do motor; use o do motor') if EFEITOS_DO_MOTOR.include?(chave)
  end

  def campos_conhecidos
    fora = campos - CAMPOS
    errors.add(:campos, "fora do cadastro de item: #{fora.join(', ')} (use #{CAMPOS.join(', ')})") if fora.any?
  end
end
