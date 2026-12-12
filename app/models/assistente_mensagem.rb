# frozen_string_literal: true

# Uma mensagem do chat do ZaraGod (04/12/2026): a pergunta do usuário ('user') ou a fala dele ('assistant', com a
# `assinatura`). Cada usuário guarda as últimas `GUARDADAS`; a troca nova expurga as que passam disso.
class AssistenteMensagem < ApplicationRecord
  self.table_name = 'assistente_mensagens'

  ROLES = %w[user assistant].freeze
  GUARDADAS = 500
  PAGINA = 20

  belongs_to :user

  validates :role, inclusion: { in: ROLES }
  validates :content, presence: true

  # A pergunta e a resposta de uma chamada que deu certo, e o expurgo das mais antigas.
  def self.guarda_a_troca!(user, pergunta, resposta)
    transaction do
      create!(user: user, role: 'user', content: pergunta)
      create!(user: user, role: 'assistant', content: resposta[:texto], assinatura: resposta[:assinatura])
      expurga!(user)
    end
  end

  def self.expurga!(user)
    corte = where(user: user).order(id: :desc).offset(GUARDADAS).limit(1).pick(:id)
    where(user: user).where('id <= ?', corte).delete_all if corte
  end

  # Uma página da conversa, da mais antiga para a mais nova: as últimas `limite` antes do id `antes` (ou as últimas).
  def self.pagina(user, antes: nil, limite: PAGINA)
    limite = limite.to_i.clamp(1, 50)
    escopo = where(user: user)
    escopo = escopo.where('id < ?', antes.to_i) if antes.present?
    lista = escopo.order(id: :desc).limit(limite + 1).to_a
    { mensagens: lista.first(limite).reverse.map(&:como_json), tem_mais: lista.size > limite }
  end

  def como_json
    { id: id, role: role, content: content, assinatura: assinatura, created_at: created_at }.compact
  end
end
