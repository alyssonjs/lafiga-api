# frozen_string_literal: true

module Api
  module V1
    module Admin
      # A FORJA do ZaraGod no compêndio de itens (06/12/2026; só DM/Admin):
      #   POST /api/v1/admin/assistente/item   { mensagens: [{ role, content }] }
      #   → 201 { resposta: { texto, proposta (null: é uma pergunta), previa, avisos, parametros_novos, modelo, restantes_hoje } }
      #   POST /api/v1/admin/assistente/item/confirmar   { proposta }
      #   → 201 { item: { tipo: magico|comum, id, slug | api_index, nome } }
      #   GET  /api/v1/admin/parametros_de_item   → 200 { parametros: [{ chave, nome, descricao, campos, exemplo }] }
      # A lógica está em `Assistente::CriaItem`, `Assistente::ConfirmaItem` e `ParametroDeItem`.
      class AssistenteItemController < ApplicationController
        before_action :authorize_site_wide_dm

        def create
          pedido = params.permit(mensagens: %i[role content])
          resposta = Assistente::CriaItem.call(user: @current_user, mensagens: pedido[:mensagens])
          json_response(
            { resposta: resposta.slice(:texto, :proposta, :previa, :avisos, :parametros_novos, :modelo, :restantes_hoje) },
            :created
          )
        rescue Assistente::Responde::PerguntaInvalida, Assistente::Responde::Recusada => e
          json_response({ errors: e.message }, :unprocessable_entity)
        rescue Assistente::Responde::LimiteAtingido => e
          json_response({ errors: e.message }, :too_many_requests)
        rescue Assistente::Responde::Indisponivel => e
          json_response({ errors: e.message }, :service_unavailable)
        end

        def confirmar
          proposta = params.require(:proposta).permit!.to_h
          item = Assistente::ConfirmaItem.call(user: @current_user, proposta: proposta)
          json_response({ item: item }, :created)
        rescue ActionController::ParameterMissing => e
          json_response({ errors: e.message }, :unprocessable_entity)
        rescue Assistente::ConfirmaItem::Invalida, ActiveRecord::RecordInvalid => e
          json_response({ errors: e.message }, :unprocessable_entity)
        end

        def parametros
          json_response({ parametros: ParametroDeItem.order(:chave).map(&:resumo) }, :ok)
        end
      end
    end
  end
end
