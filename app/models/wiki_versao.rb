# frozen_string_literal: true

# Uma versão da Wiki (05/12/2026): o retrato de antes e de depois de uma seção ou página que o ZaraGod gravou, para o
# histórico e o "Desfazer" (`Assistente::WikiDoMestre`). O retrato da página: `section`, `slug`, `data`, `position`;
# o da seção: `slug`, `label`, `description`, `icon_name`, `position`.
class WikiVersao < ApplicationRecord
  self.table_name = 'wiki_versoes'

  # `ordem` (05/12/2026): reordenar seções ou páginas; o retrato é `{tipo: secoes|paginas, secao, posicoes: {slug:
  # posição}}` e `secao` é `*` quando são as seções.
  ALVOS = %w[secao pagina ordem].freeze
  ACOES = %w[cria_secao edita_secao cria_pagina edita_pagina ordena_secoes ordena_paginas move_pagina].freeze

  belongs_to :user

  validates :alvo, inclusion: { in: ALVOS }
  validates :acao, inclusion: { in: ACOES }
  validates :secao, :resumo, presence: true
  validates :depois, presence: true

  scope :recentes, -> { order(id: :desc) }

  def self.retrato_da_pagina(pagina)
    { 'section' => pagina.section, 'slug' => pagina.slug, 'data' => pagina.data || {}, 'position' => pagina.position }
  end

  def self.retrato_da_secao(secao)
    { 'slug' => secao.slug, 'label' => secao.label, 'description' => secao.description,
      'icon_name' => secao.icon_name, 'position' => secao.position }
  end

  def desfeita?
    desfeita_em.present?
  end

  def as_payload
    { id: id, alvo: alvo, acao: acao, secao: secao, slug: slug, resumo: resumo, quem: user&.username,
      quando: created_at, desfeita_em: desfeita_em }
  end
end
