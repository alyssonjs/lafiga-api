# frozen_string_literal: true

module Api
  module V1
    module Admin
      # A PERSONALIDADE do ZaraGod, editável pelo mestre do site (DM ou Admin) em /dm/zaragod:
      #   GET   /api/v1/admin/assistente/configuracao
      #   PATCH /api/v1/admin/assistente/configuracao { configuracao: { personalidade: '...' } }
      # → 200 { configuracao: { personalidade, personalidade_padrao, personalizada, updated_at, updated_by } }
      # A personalidade vazia volta à padrão do código. Os limites de segurança não passam por aqui.
      class AssistenteConfiguracaoController < ApplicationController
        before_action :authorize_site_wide_dm

        def show
          json_response({ configuracao: corpo(AssistenteConfiguracao.atual) })
        end

        def update
          configuracao = AssistenteConfiguracao.atual
          texto = params.require(:configuracao).permit(:personalidade)[:personalidade].to_s.strip
          configuracao.assign_attributes(personalidade: texto.presence, updated_by: @current_user)
          if configuracao.save
            json_response({ configuracao: corpo(configuracao) })
          else
            json_response({ errors: configuracao.errors.full_messages }, :unprocessable_entity)
          end
        end

        private

        def corpo(configuracao)
          {
            personalidade: configuracao.personalidade_efetiva,
            personalidade_padrao: Assistente::Persona::PERSONALIDADE_PADRAO,
            personalizada: configuracao.personalizada?,
            updated_at: configuracao.updated_at,
            updated_by: configuracao.updated_by&.username
          }
        end
      end
    end
  end
end
