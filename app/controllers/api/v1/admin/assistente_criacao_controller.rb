# frozen_string_literal: true

module Api
  module V1
    module Admin
      # O ZaraGod criador dentro da sessão (C1 03/12/2026; só DM/Admin):
      #   POST /api/v1/admin/assistente/criacao   { mensagens: [{ role, content }], schedule_id? (o grupo da mesa vai junto) }
      #   → 201 { resposta: { texto, proposta (Hash ou null: é uma pergunta), previa, avisos, modelo, restantes_hoje } }
      #   POST /api/v1/admin/assistente/criacao/confirmar   { schedule_id, proposta }
      #   → 201 { criacao: { tipo, character_id, sheet_id, monster_slug, combat_npc_id, itens_criados } }
      # A lógica está em `Assistente::CriaNaSessao` e `Assistente::ConfirmaCriacao`.
      class AssistenteCriacaoController < ApplicationController
        before_action :authorize_site_wide_dm

        def create
          pedido = params.permit(:schedule_id, mensagens: %i[role content])
          pagina = pedido[:schedule_id].to_s =~ /\A\d+\z/ ? "/sessions/#{pedido[:schedule_id]}" : nil
          resposta = Assistente::CriaNaSessao.call(user: @current_user, mensagens: pedido[:mensagens], pagina: pagina)
          json_response({ resposta: resposta.slice(:texto, :proposta, :previa, :avisos, :modelo, :restantes_hoje) }, :created)
        rescue Assistente::Responde::PerguntaInvalida, Assistente::Responde::Recusada => e
          json_response({ errors: e.message }, :unprocessable_entity)
        rescue Assistente::Responde::LimiteAtingido => e
          json_response({ errors: e.message }, :too_many_requests)
        rescue Assistente::Responde::Indisponivel => e
          json_response({ errors: e.message }, :service_unavailable)
        end

        def confirmar
          schedule = Schedule.find(params.require(:schedule_id))
          proposta = params.require(:proposta).permit!.to_h
          criacao = Assistente::ConfirmaCriacao.call(user: @current_user, schedule: schedule, proposta: proposta)
          json_response({ criacao: criacao }, :created)
        rescue ActiveRecord::RecordNotFound
          json_response({ errors: 'Sessão não encontrada.' }, :not_found)
        rescue ActionController::ParameterMissing => e
          json_response({ errors: e.message }, :unprocessable_entity)
        rescue Assistente::ConfirmaCriacao::Invalida, ActiveRecord::RecordInvalid => e
          json_response({ errors: e.message }, :unprocessable_entity)
        end
      end
    end
  end
end
