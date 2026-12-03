# frozen_string_literal: true

module Api
  module V1
    # O ZARAGOD, o assistente do site: POST /api/v1/assistente
    #   { mensagens: [{ role: 'user'|'assistant', content: '...' }, ...], pagina: '/home' }  (o histórico, a A1)
    #   { pergunta: '...' }                                                                 (uma pergunta, a A0)
    # → 201 { resposta: { texto, modelo, uso, restantes_hoje } }. Qualquer usuário logado. A lógica está em
    # `Assistente::Responde`.
    class AssistenteController < ApplicationController
      before_action :authorize_request

      def create
        resposta = Assistente::Responde.call(
          user: @current_user,
          pergunta: assistente_params[:pergunta],
          mensagens: assistente_params[:mensagens],
          pagina: assistente_params[:pagina]
        )
        json_response({ resposta: resposta }, :created)
      rescue Assistente::Responde::PerguntaInvalida => e
        json_response({ errors: e.message }, :unprocessable_entity)
      rescue Assistente::Responde::LimiteAtingido => e
        json_response({ errors: e.message }, :too_many_requests)
      rescue Assistente::Responde::Recusada => e
        json_response({ errors: e.message }, :unprocessable_entity)
      rescue Assistente::Responde::Indisponivel => e
        json_response({ errors: e.message }, :service_unavailable)
      end

      private

      def assistente_params
        params.permit(:pergunta, :pagina, mensagens: %i[role content])
      end
    end
  end
end
